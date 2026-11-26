variable "project_id" {
  description = "GCP Project ID"
  type        = string
}

variable "region" {
  description = "GCP Region"
  type        = string
  default     = "us-central1"
}

variable "db_user" {
  description = "MySQL database user"
  type        = string
  default     = "wp_user"
}

variable "db_password" {
  description = "MySQL database password"
  type        = string
  sensitive   = true
}
