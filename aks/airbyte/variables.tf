variable "environment" {
  type        = string
  description = "Current application environment"
}

variable "azure_resource_prefix" {
  type        = string
  description = "Prefix of Azure resources for the service"
}

variable "service_name" {
  type        = string
  description = "Name of the service"
}

variable "service_short" {
  type        = string
  description = "Short name of the service"
}

variable "host_name" {
  type        = string
  description = "Host name"
}

variable "database_name" {
  type        = string
  description = "database name"
}

variable "repl_password" {
  type        = string
  description = "Password of the replication user"
  sensitive   = true
  default     = null
}

variable "workspace_id" {
  type        = string
  description = "Airbyte workspace id"
  sensitive   = true
  default     = null
}

variable "connection_status" {
  type        = string
  default     = null
  description = "Connectin status, either active or inactive"
}

variable "schedule_type" {
  type        = string
  default     = "cron"
  description = "Connection schedule type, either manual or cron. Cron will run on hourly schedule"
}

variable "server_url" {
  type        = string
  default     = null
  sensitive   = true
  description = "Server url"
}

variable "config_map_ref" {
  description = "formerly: module.application_configuration.kubernetes_config_map_name"
  type        = string
}

variable "secret_ref" {
  description = "formerly: module.application_configuration.kubernetes_secret_name"
  type        = string
}

variable "cpu" {
  description = "formerly: module.cluster_data.configuration_map.cpu_min"
  type        = string
}

variable "docker_image" {
  type        = string
  description = "Current application environment"
}

variable "postgres_version" {
  type        = string
  description = "postgres version"
}

variable "postgres_url" {
  type        = string
  sensitive   = true
  description = "Postgres connection url"
}

variable "connection_streams" {
  type        = string
  sensitive   = true
  description = "connection stream configuration (no longer used)"
  default     = null
}

variable "client_id" {
  type        = string
  sensitive   = true
  description = "Airbyte client id"
}

variable "client_secret" {
  type        = string
  sensitive   = true
  description = "Airbyte client secret"
}

variable "use_azure" {
  type        = bool
  description = "Whether to deploy using Azure Postgres"
}

variable "gcp_bq_sa" {
  type        = string
  description = "Email of the app's BigQuery service account, usually module.dfe_analytics service_account_email"
  default     = null
}

variable "gcp_bq_sa_enabled" {
  type        = bool
  description = "Grant gcp_bq_sa access to the dataset and taxonomy. Set to true when gcp_bq_sa is only known after apply, for example in a new review app. Default: true when gcp_bq_sa is set"
  default     = null
}

variable "is_rails_application" {
  type        = bool
  default     = true
  description = "Whether to run the Airbyte deployment rake task in the application container"
}

variable "is_dotnet_application" {
  type        = bool
  default     = false
  description = "Whether to run the Airbyte deployment script in the application container"
}

variable "dotnet_application_directory" {
  type        = string
  default     = ""
  description = "The path to application containing the dfe-analytics directory"
}

variable "use_legacy_dotnet_shim" {
  type        = bool
  default     = true
  description = "Whether to run the Airbyte deployment using the apply-config.sh shell script rather than the dfe-analytics executable. The executable does not need a shell in the image but requires a recent version of DfeAnalytics.EFCore"
}

variable "airbyte_sync_mode" {
  type        = string
  default     = "incremental_append"
  description = "The Airbyte sync mode"

  validation {
    condition     = contains(["incremental_append", "incremental_deduped_history"], var.airbyte_sync_mode)
    error_message = "Sync mode must be incremental_append, or incremental_deduped_history."
  }
}

variable "additional_policy_tags" {
  type        = map(string)
  default     = {}
  description = "A map of policy tag aliases to tag IDs"
}

variable "skip_policy_tags" {
  type        = bool
  default     = false
  description = "Whether to skip applying policy tags to tables in Big Query"
}

locals {
  # Known at plan time even when gcp_bq_sa is not, so the counts in gcp.tf stay valid
  use_bq_sa = var.gcp_bq_sa_enabled != null ? var.gcp_bq_sa_enabled : var.gcp_bq_sa != null

  source_name      = "${var.azure_resource_prefix}-${var.service_short}-${var.environment}-pg-source"
  destination_name = "${var.azure_resource_prefix}-${var.service_short}-${var.environment}-bq-destination"
  connection_name  = "${var.azure_resource_prefix}-${var.service_short}-${var.environment}-airbyte-conn"

  dotnet_application_directory = coalesce(trimsuffix(var.dotnet_application_directory, "/"), ".")

  cron_expression = var.schedule_type == "cron" ? "0 */15 * * * ? UTC" : null # Cron schedule for syncs every hour on the hour

  original_repl_password = var.repl_password != null ? var.repl_password : random_password.password[0].result
  # Remove sequences of multiple dollar signs. Fix setting up the database password
  # on the container as we use a shell environment variable for that
  replication_password = replace(local.original_repl_password, "/\\$+/", "$")

  template_variable_map = {
    repl_password = local.replication_password
    database_name = var.database_name
  }

  sqlCommand      = templatefile("${path.module}/files/airbyte.sql.tmpl", local.template_variable_map)
  sql_secret_hash = substr(sha1("${local.sqlCommand}"), 0, 12)

  airbyte_db_name_full = "${var.service_short}-${var.environment}-ab-db-init-${kubernetes_secret.airbyte-sql.metadata[0].name}"

  airbyte_db_name = length(local.airbyte_db_name_full) < 64 ? local.airbyte_db_name_full : "${var.service_short}-${var.environment}-ab-db-init-absql${local.sql_secret_hash}"
}
