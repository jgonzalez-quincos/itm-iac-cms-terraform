output "cms_url" {
  description = "Live URL of the WordPress CMS"
  value       = google_cloud_run_v2_service.wordpress.uri
}

output "cloud_sql_connection" {
  description = "Cloud SQL connection name"
  value       = google_sql_database_instance.mysql.connection_name
}
