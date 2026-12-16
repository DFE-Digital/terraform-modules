variable "zone" {}
variable "front_door_name" {}
variable "resource_group_name" {}
variable "domains" {
  description = <<EOF
    List of subdomains of the zone e.g. "staging". For apex domain use "apex" or "apex<something>" if apex is already in use.
    The length of "<domain>.<zone>" cannot exceed 64 characters.
  EOF
}
variable "environment" {}
variable "host_name" {
  default     = "not-in-use.education.gov.uk"
  description = "Origin host name ie domain to where front door sends the requests. It may not be used if all requests are redirected."
}

variable "null_host_header" {
  nullable    = false
  default     = false
  description = "The origin_host_header for the azurerm_cdn_frontdoor_origin resource will be var.host_name (if false) or null (if true). If null then the host name from the incoming request will be used."
}

variable "rule_set_ids" {
  type     = list(any)
  nullable = false
  default  = []
}

variable "multiple_hosted_zones" {
  type     = bool
  nullable = false
  default  = false
}

variable "cached_paths" {
  type        = list(string)
  default     = []
  description = "List of path patterns such as /packs/* that front door will cache"
}

variable "exclude_cnames" {
  nullable    = false
  default     = []
  description = "Don't create the CNAME for this record from var.domains. We set this when we want to configure front door for a services domain that we are migrating so we do not need to wait for the certificate to validate and front door to propagate the configuration."
}

variable "redirect_rules" {
  type        = list(any)
  nullable    = false
  default     = []
  description = <<EOF
    List of ordered redirect rules with format:
    [
      {
        "from-domain": "One of the domains from var.domains to redirect from",
        "to-domain": "Redirect destination domain",
        "to-path": "Optional path appended to the destination URL. If not provided, the path will be the same as in the incoming request",
        "to-query-string": "Optional path appended to the destination URL. If not provided, defaults to empty string"
      },
      {
        ...
      }
    ]
  EOF
}

variable "rate_limit" {
  type        = list(any)
  nullable    = false
  default     = []
  description = "list of custom rate limit rules to apply"
}

variable "allow_aks" {
  type        = bool
  nullable    = false
  default     = false
  description = "allow all ingress from the aks cluster when a rate limit rule is active"
}

variable "block_ip" {
  type        = bool
  nullable    = false
  default     = false
  description = "create a specific IP block rule that is disabled. Makes it easier to add an IP and then enable the rule if required."
}

variable "rate_limit_max" {
  type        = number
  default     = null
  description = "create a block rule that will limit any IP that goes above var.rate_limit_max over a 5 minute period"
}

variable "dont_block_nonprod" {
  type        = bool
  default     = false
  description = "override to prevent nonprod traffic being limited to the UK"
}

variable "notify_callback_path" {
  type        = string
  default     = null
  description = "Path of the GOV.UK Notify callback endpoint, e.g. /notify/callback. When nonprod traffic is limited to the UK, requests to this path from Ireland are allowed and skip the other custom rules, including rate limits"

  validation {
    condition     = var.notify_callback_path == null || can(regex("^/[^/]", var.notify_callback_path))
    error_message = "notify_callback_path must start with / followed by a path, e.g. /notify/callback"
  }
}