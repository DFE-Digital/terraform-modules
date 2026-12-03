locals {
  # Job names are copied into the job-name label, which is limited to 63 characters.
  # Only the service name is shortened, so the environment and job name stay readable.
  name_suffix = "-${var.environment}-${var.job_name}"
  app_label = (
    length(local.name_suffix) < 63
    ? "${trim(substr(var.service_name, 0, 63 - length(local.name_suffix)), "-")}${local.name_suffix}"
    : trim(substr("${var.service_name}${local.name_suffix}", 0, 63), "-")
  )

  logit_annotations = var.enable_logit ? {
    "logit.io/send"        = "true"
    "fluentbit.io/exclude" = "true"
  } : {}

  gcp_wif_label = var.enable_gcp_wif ? {
    "azure.workload.identity/use" = "true"
  } : {}
}

resource "kubernetes_job" "main" {
  metadata {
    name      = local.app_label
    namespace = var.namespace
  }

  spec {
    template {
      metadata {
        labels      = merge({ app = local.app_label }, local.gcp_wif_label)
        annotations = local.logit_annotations
      }

      spec {
        service_account_name = var.enable_gcp_wif ? "gcp-wif" : null

        container {
          name    = var.job_name
          image   = var.docker_image
          command = var.commands
          args    = var.arguments
          env_from {
            config_map_ref {
              name = var.config_map_ref
            }
          }

          env_from {
            secret_ref {
              name = var.secret_ref
            }
          }

          resources {
            requests = {
              cpu    = var.cpu
              memory = var.max_memory
            }
            limits = {
              cpu    = 1
              memory = var.max_memory
            }
          }

          security_context {
            allow_privilege_escalation = false

            seccomp_profile {
              type = "RuntimeDefault"
            }

            capabilities {
              drop = ["ALL"]
              add  = ["NET_BIND_SERVICE"]
            }
          }
        }

        restart_policy = "Never"
      }
    }

    backoff_limit = 0
  }

  wait_for_completion = true

  timeouts {
    create = var.timeout
    update = var.timeout
  }
}
