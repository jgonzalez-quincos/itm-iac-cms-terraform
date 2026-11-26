# 1. Enable required GCP APIs
resource "google_project_service" "apis" {
  for_each = toset([
    "run.googleapis.com",
    "sqladmin.googleapis.com",
    "monitoring.googleapis.com",
    "logging.googleapis.com",
    "iam.googleapis.com"
  ])
  service            = each.value
  disable_on_destroy = false
}

# 2. Dedicated Service Account for Cloud Run -> Cloud SQL access
resource "google_service_account" "cms_sa" {
  account_id   = "wordpress-cms-sa"
  display_name = "WordPress Cloud Run Service Account"
  depends_on   = [google_project_service.apis]
}

resource "google_project_iam_member" "cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.cms_sa.email}"
}

# 3. Managed Relational Database (Cloud SQL - MySQL 8.0)
resource "google_sql_database_instance" "mysql" {
  name                = "cms-mysql-instance"
  database_version    = "MYSQL_8_0"
  region              = var.region
  deletion_protection = false

  settings {
    tier = "db-f1-micro"
    backup_configuration {
      enabled = false
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_sql_database" "wordpress_db" {
  name     = "wordpress"
  instance = google_sql_database_instance.mysql.name
}

resource "google_sql_user" "wordpress_user" {
  name     = var.db_user
  instance = google_sql_database_instance.mysql.name
  password = var.db_password
}

# 4. Containerized Service (Cloud Run running WordPress CMS)
resource "google_cloud_run_v2_service" "wordpress" {
  name                = "wordpress-cms"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = google_service_account.cms_sa.email

    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.mysql.connection_name]
      }
    }

    containers {
      image = "wordpress:php8.2-apache"

      ports {
        container_port = 80
      }

      env {
        name  = "WORDPRESS_DB_HOST"
        value = "localhost:/cloudsql/${google_sql_database_instance.mysql.connection_name}"
      }
      env {
        name  = "WORDPRESS_DB_USER"
        value = var.db_user
      }
      env {
        name  = "WORDPRESS_DB_PASSWORD"
        value = var.db_password
      }
      env {
        name  = "WORDPRESS_DB_NAME"
        value = google_sql_database.wordpress_db.name
      }

      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }
    }
  }

  depends_on = [
    google_sql_database.wordpress_db,
    google_sql_user.wordpress_user,
    google_project_iam_member.cloudsql_client
  ]
}

# Allow public HTTP access to the CMS
resource "google_cloud_run_v2_service_iam_member" "public" {
  location = google_cloud_run_v2_service.wordpress.location
  name     = google_cloud_run_v2_service.wordpress.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# 5. Observability: Uptime Check + Alert Policy
locals {
  cms_host = replace(google_cloud_run_v2_service.wordpress.uri, "https://", "")
}

resource "google_monitoring_uptime_check_config" "cms_uptime" {
  display_name = "WordPress CMS Uptime Check"
  timeout      = "10s"
  period       = "300s"

  http_check {
    path         = "/"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      project_id = var.project_id
      host       = local.cms_host
    }
  }

  depends_on = [google_cloud_run_v2_service.wordpress]
}

resource "google_monitoring_alert_policy" "cms_downtime_alert" {
  display_name = "WordPress CMS Down Alert"
  combiner     = "OR"

  conditions {
    display_name = "Uptime check failed"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\""
      duration        = "300s"
      comparison      = "COMPARISON_LT"
      threshold_value = 1
      aggregations {
        alignment_period     = "300s"
        per_series_aligner   = "ALIGN_FRACTION_TRUE"
        cross_series_reducer = "REDUCE_MEAN"
      }
    }
  }

  depends_on = [google_monitoring_uptime_check_config.cms_uptime]
}
