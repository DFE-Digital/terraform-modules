resource "azurerm_linux_web_app" "main" {
  count = var.app_type == "linux_web" ? 1 : 0

  name                = "${local.resource_name_prefix}${var.config_short}-${var.web_app_name}-wa"
  location            = data.azurerm_resource_group.main.location
  resource_group_name = data.azurerm_resource_group.main.name
  service_plan_id     = var.service_plan_id
  app_settings = {
    for key, value in local.effective_app_settings :
    replace(key, ":", "__") => value
  }
  public_network_access_enabled = var.public_network_access_enabled
  https_only                    = true
  virtual_network_subnet_id     = var.subnet_id

  dynamic "identity" {
    for_each = var.use_system_assigned_identity || var.use_user_assigned_identity ? [1] : []

    content {
      identity_ids = var.use_user_assigned_identity ? var.user_assigned_identity_ids : null
      type         = var.use_system_assigned_identity ? (var.use_user_assigned_identity ? "SystemAssigned, UserAssigned" : "SystemAssigned") : "UserAssigned"
    }
  }

  key_vault_reference_identity_id = local.key_vault_reference_identity_id

  logs {
    detailed_error_messages = var.logs.detailed_error_messages
    failed_request_tracing  = var.logs.failed_request_tracing
    dynamic "http_logs" {
      for_each = try(var.logs.http_logs.file_system, null) == null ? [] : [var.logs.http_logs.file_system]

      content {
        file_system {
          retention_in_days = http_logs.value.retention_in_days
          retention_in_mb   = http_logs.value.retention_in_mb
        }
      }
    }
  }

  site_config {
    always_on                = var.always_on
    ftps_state               = var.ftps_state
    health_check_path        = var.health_check_path
    http2_enabled            = true
    minimum_tls_version      = "1.2"
    remote_debugging_enabled = false
    vnet_route_all_enabled   = true
    worker_count             = var.worker_count
    application_stack {
      docker_image_name   = try(var.application_stack.docker_image_name, null)
      docker_registry_url = try(var.application_stack.docker_registry_url, null)
    }
  }

  dynamic "sticky_settings" {
    for_each = length(var.sticky_app_settings) > 0 ? [1] : []

    content {
      app_setting_names = var.sticky_app_settings
    }
  }

  lifecycle {
    ignore_changes = [tags]
  }
}

resource "azurerm_linux_web_app_slot" "main" {
  for_each = var.app_type == "linux_web" ? var.slots : {}

  name           = each.key
  app_service_id = azurerm_linux_web_app.main[0].id

  app_settings = {
    for key, value in merge(
      local.effective_app_settings,
      each.value.app_settings,
      local.slot_environment_settings[each.key]
    ) :
    replace(key, ":", "__") => value
  }

  https_only = true

  site_config {
    always_on                = var.always_on
    ftps_state               = var.ftps_state
    health_check_path        = var.health_check_path
    http2_enabled            = true
    minimum_tls_version      = "1.2"
    remote_debugging_enabled = false
    vnet_route_all_enabled   = true
    worker_count             = var.worker_count

    application_stack {
      docker_image_name   = try(var.application_stack.docker_image_name, null)
      docker_registry_url = try(var.application_stack.docker_registry_url, null)
    }
  }

  lifecycle {
    ignore_changes = [tags]
  }
}
