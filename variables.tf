variable "github_owner" {
  description = "GitHub organization or user that owns the repositories."
  type        = string
}

variable "github_app_id" {
  description = "Numeric GitHub App ID."
  type        = string
}

variable "github_client_id" {
  description = "GitHub App Client ID published as the APP_CLIENT_ID Actions variable."
  type        = string
}

variable "github_app_installation_id" {
  description = "Numeric installation ID for the GitHub App on the repository owner."
  type        = string
}

variable "github_app_private_key_secret" {
  description = "OCID of the OCI Vault secret containing the GitHub App PEM private key."
  type        = string
}

variable "repositories" {
  description = "Per-repository overrides merged over discovered public, non-archived repositories."
  type = map(object({
    existing               = optional(bool, true)
    description            = optional(string, "")
    visibility             = optional(string, "public")
    is_template            = optional(bool, false)
    required_status_checks = optional(set(string), ["checks / Required"])
  }))
  default = {}

  validation {
    condition = alltrue([
      for repository in values(var.repositories) :
      contains(["public", "private", "internal"], repository.visibility)
    ])
    error_message = "Repository visibility must be public, private, or internal."
  }
}

variable "managed_repository_names" {
  description = "Optional scope filter. Empty manages all discovered repositories; otherwise only the named repositories are managed."
  type        = set(string)
  default     = []
}

variable "github_webhook" {
  description = "OCID of the OCI Vault secret containing the complete webhook URL."
  type        = string
}

variable "github_ssh_dev_actions_private_key" {
  description = "OCID of the OCI Vault secret containing SSH_DEV_ACTIONS_PRIVATE_KEY."
  type        = string
}

variable "github_ssh_dev_host" {
  description = "OCID of the OCI Vault secret containing SSH_DEV_HOST."
  type        = string
}

variable "github_ssh_dev_user" {
  description = "OCID of the OCI Vault secret containing SSH_DEV_USER."
  type        = string
}

variable "github_ssh_prod_actions_private_key" {
  description = "OCID of the OCI Vault secret containing SSH_PROD_ACTIONS_PRIVATE_KEY."
  type        = string
}

variable "github_ssh_prod_host" {
  description = "OCID of the OCI Vault secret containing SSH_PROD_HOST."
  type        = string
}

variable "github_ssh_prod_user" {
  description = "OCID of the OCI Vault secret containing SSH_PROD_USER."
  type        = string
}

variable "webhook_events" {
  description = "GitHub events sent to the alerts webhook."
  type        = set(string)
  default = [
    "issues",
    "pull_request",
    "push",
    "repository_vulnerability_alert",
    "workflow_run",
  ]
}
