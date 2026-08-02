# Existing GitHub repositories must be associated with their Terraform resource
# address before Terraform can update them. This import is a no-op after the
# repository is present in state.
import {
  for_each = {
    for name, repository in local.repositories : name => repository
    if repository.existing
  }

  to = github_repository.repository[each.key]
  id = each.key
}

data "oci_secrets_secretbundle" "github_app_private_key" {
  secret_id = var.github_app_private_key_secret
  stage     = "CURRENT"
}

data "oci_secrets_secretbundle" "webhook_url" {
  secret_id = var.github_webhook
  stage     = "CURRENT"
}

locals {
  ssh_secret_ocids = {
    SSH_DEV_ACTIONS_PRIVATE_KEY  = var.github_ssh_dev_actions_private_key
    SSH_DEV_HOST                 = var.github_ssh_dev_host
    SSH_DEV_USER                 = var.github_ssh_dev_user
    SSH_PROD_ACTIONS_PRIVATE_KEY = var.github_ssh_prod_actions_private_key
    SSH_PROD_HOST                = var.github_ssh_prod_host
    SSH_PROD_USER                = var.github_ssh_prod_user
  }
}

data "oci_secrets_secretbundle" "ssh" {
  for_each = local.ssh_secret_ocids

  secret_id = each.value
  stage     = "CURRENT"
}

data "github_repositories" "owned_public" {
  query            = "user:${var.github_owner} archived:false is:public"
  results_per_page = 100
}

locals {
  discovered_repository_names = length(var.managed_repository_names) == 0 ? (
    toset(data.github_repositories.owned_public.names)
    ) : setintersection(
    toset(data.github_repositories.owned_public.names),
    var.managed_repository_names,
  )
}

data "github_repository" "owned_public" {
  for_each = local.discovered_repository_names

  full_name = "${var.github_owner}/${each.key}"
}

locals {
  github_app_private_key = base64decode(
    data.oci_secrets_secretbundle.github_app_private_key.secret_bundle_content[0].content
  )
  webhook_url = base64decode(
    data.oci_secrets_secretbundle.webhook_url.secret_bundle_content[0].content
  )
  ssh_secret_values = {
    for name, secret in data.oci_secrets_secretbundle.ssh :
    name => base64decode(secret.secret_bundle_content[0].content)
  }

  discovered_repositories = {
    for name, repository in data.github_repository.owned_public : name => {
      existing               = true
      description            = repository.description
      visibility             = repository.visibility
      is_template            = repository.is_template
      required_status_checks = toset(["checks / Required"])
    }
  }

  # Explicit entries override discovered metadata and compliance options. A
  # non-empty managed_repository_names set limits the complete resource graph.
  repositories_unfiltered = merge(local.discovered_repositories, var.repositories)
  repositories = length(var.managed_repository_names) == 0 ? local.repositories_unfiltered : {
    for name, repository in local.repositories_unfiltered : name => repository
    if contains(var.managed_repository_names, name)
  }

  app_credential_repositories = {
    for name, repository in local.repositories : name => repository
    if startswith(name, "app-") || startswith(name, "iac-")
  }

  actions_ssh_repositories = setintersection(
    toset(keys(local.repositories)),
    toset(["iac-ansible", "iac-cd"]),
  )
  actions_ssh_secrets = merge([
    for repository in local.actions_ssh_repositories : {
      for name, value in local.ssh_secret_values :
      "${repository}:${name}" => {
        repository = repository
        name       = name
        value      = value
      }
    }
  ]...)
  dependabot_ssh_secrets = contains(keys(local.repositories), "iac-cd") ? {
    for name in ["SSH_DEV_ACTIONS_PRIVATE_KEY", "SSH_DEV_HOST", "SSH_DEV_USER"] :
    name => local.ssh_secret_values[name]
  } : {}
}

resource "github_repository" "repository" {
  for_each = local.repositories

  name        = each.key
  description = each.value.description
  visibility  = each.value.visibility

  has_issues      = true
  has_wiki        = false
  has_discussions = false
  has_projects    = false
  is_template     = each.value.is_template

  allow_auto_merge       = true
  allow_merge_commit     = true
  allow_rebase_merge     = true
  allow_squash_merge     = true
  allow_update_branch    = true
  delete_branch_on_merge = true

  security_and_analysis {
    secret_scanning {
      status = "disabled"
    }
    secret_scanning_push_protection {
      status = "disabled"
    }
  }

  archive_on_destroy = true

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [description]
  }
}

# The branch must already exist. Existing repositories should be imported before
# applying this resource; see README.md.
resource "github_branch_default" "main" {
  for_each = local.repositories

  repository = github_repository.repository[each.key].name
  branch     = "main"
}

resource "github_repository_ruleset" "protect_main" {
  for_each = local.repositories

  name        = "Protect Main"
  repository  = github_repository.repository[each.key].name
  target      = "branch"
  enforcement = "active"

  # Repository administrators, including the owner of a personal repository,
  # can bypass Protect Main when an exceptional change is necessary.
  bypass_actors {
    actor_id    = 5
    actor_type  = "RepositoryRole"
    bypass_mode = "always"
  }

  conditions {
    ref_name {
      include = ["refs/heads/main"]
      exclude = []
    }
  }

  rules {
    deletion                = true
    non_fast_forward        = true
    required_linear_history = false

    pull_request {
      allowed_merge_methods             = ["merge", "squash", "rebase"]
      dismiss_stale_reviews_on_push     = false
      require_code_owner_review         = false
      require_last_push_approval        = false
      required_approving_review_count   = 0
      required_review_thread_resolution = false
    }

    dynamic "required_status_checks" {
      for_each = length(each.value.required_status_checks) > 0 ? [1] : []

      content {
        strict_required_status_checks_policy = true
        do_not_enforce_on_create             = true

        dynamic "required_check" {
          for_each = each.value.required_status_checks

          content {
            context        = required_check.value
            integration_id = 15368 # GitHub Actions
          }
        }
      }
    }
  }
}

resource "github_actions_repository_permissions" "repository" {
  for_each = local.repositories

  repository      = github_repository.repository[each.key].name
  enabled         = true
  allowed_actions = "all"
}

resource "github_workflow_repository_permissions" "repository" {
  for_each = local.repositories

  repository                       = github_repository.repository[each.key].name
  default_workflow_permissions     = "read"
  can_approve_pull_request_reviews = false
}

resource "github_actions_secret" "ssh" {
  for_each = local.actions_ssh_secrets

  repository  = each.value.repository
  secret_name = each.value.name
  value       = each.value.value
}

resource "github_actions_variable" "app_client_id" {
  for_each = local.app_credential_repositories

  repository    = each.key
  variable_name = "APP_CLIENT_ID"
  value         = var.github_client_id
}

resource "github_actions_secret" "app_private_key" {
  for_each = local.app_credential_repositories

  repository  = each.key
  secret_name = "APP_PRIVATE_KEY"
  value       = local.github_app_private_key
}

resource "github_dependabot_secret" "app_private_key" {
  for_each = local.app_credential_repositories

  repository  = each.key
  secret_name = "APP_PRIVATE_KEY"
  value       = local.github_app_private_key
}

resource "github_dependabot_secret" "ssh_dev" {
  for_each = local.dependabot_ssh_secrets

  repository  = "iac-cd"
  secret_name = each.key
  value       = each.value
}

resource "github_repository_webhook" "alerts" {
  for_each = local.repositories

  repository = github_repository.repository[each.key].name

  configuration {
    url          = local.webhook_url
    content_type = "json"
    insecure_ssl = false
  }

  active = true
  events = var.webhook_events
}
