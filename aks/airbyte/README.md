# Airbyte
Create resources in Azure and Google cloud for airbyte to send data to BigQuery

## Terraform documentation
For the list of requirement, inputs, outputs, resources... check the [terraform module documentation](tfdocs.md).

# Configure a service to use Airbyte

This guide explains how to configure a service to replicate data from Azure PostgreSQL to Google BigQuery using Airbyte.

## Overview

The setup consists of the following steps. Each numbered step below matches this list.

1. Authenticate with Google Cloud (step 1).
2. Check the existing Google Cloud resources (step 2).
3. Create any missing Google Cloud resources, including the `Airbyte_workflow_IAM` role binding (step 3).
4. Create the Airbyte base resources and workspace (step 4).
5. Add the required secrets to Azure Key Vault (step 5).
6. Configure PostgreSQL logical replication (step 6).
7. Add the Airbyte Terraform provider, module, variables and locals (steps 7 to 9).
8. Add the application environment variables and secrets (steps 11 and 12). Step 10 is legacy and can be skipped.
9. Enable Airbyte in the application, if it is a Rails service (step 13).
10. Deploy and enable the Airbyte connection (step 14).
11. Validate the connection in the Airbyte UI (step 15).
12. Enable PostgreSQL monitoring (step 16).

Also read [.NET services](#net-services), [Review apps](#review-apps) and [Rollout order](#rollout-order).

## Prerequisites

Before starting, make sure:

- You have the `Owner` role on the relevant Google Cloud project.
- You know the target:
  - service repository
  - environment
  - Azure Kubernetes namespace
  - Google Cloud project
  - BigQuery project
- The service uses the shared Terraform modules from `teacher-services-cloud`.
- You have access to the relevant Azure Key Vault.
- You have agreed a deployment window with the service technical lead.
- DFE Analytics is on version 1.16.1 or higher.

> Enabling PostgreSQL logical replication can trigger several database server restarts. Agree a suitable time before merging the change.

## 1. Authenticate with Google Cloud

Run:

```shell
gcloud auth application-default login
```

Then:

1. Open the link provided by the command.
2. Select your DfE email address.
3. Select **Continue**.
4. Select **Continue** again.
5. Copy the provided code.
6. Paste the code into your terminal.

List the projects you can access:

```shell
gcloud projects list
```

Set the project used by subsequent commands:

```shell
gcloud config set project <PROJECT_ID>
```

Confirm the active account and project:

```shell
gcloud config list
```

## 2. Check the existing Google Cloud resources

Some of the required resources may already exist. Check them before running any create commands.

### 2.1 Get the project number

The project number is required when constructing Workload Identity Federation principal sets.

```shell
gcloud projects describe <PROJECT_ID> \
  --format="value(projectNumber)"
```

### 2.2 Get the Data Catalog taxonomy

```shell
gcloud data-catalog taxonomies list \
  --location=europe-west2 \
  --format="value(name)"
```

The returned path contains the taxonomy ID:

```text
projects/<PROJECT_ID>/locations/europe-west2/taxonomies/<TAXONOMY_ID>
```

Record the numeric `<TAXONOMY_ID>` for the Terraform configuration.

### 2.3 Get the `hidden` policy tag

```shell
gcloud data-catalog taxonomies policy-tags list \
  --taxonomy="projects/<PROJECT_ID>/locations/europe-west2/taxonomies/<TAXONOMY_ID>" \
  --location="europe-west2" \
  --filter="displayName:hidden" \
  --format="value(name)"
```

The returned path contains the policy tag ID:

```text
projects/<PROJECT_ID>/locations/europe-west2/taxonomies/<TAXONOMY_ID>/policyTags/<POLICY_TAG_ID>
```

Record the numeric `<POLICY_TAG_ID>` for the Terraform configuration.

### 2.4 Get the Cloud KMS key ring

```shell
gcloud kms keyrings list \
  --location=europe-west2 \
  --project=<PROJECT_ID>
```

Record the key ring name.

### 2.5 Get the Cloud KMS key

```shell
gcloud kms keys list \
  --location=europe-west2 \
  --keyring=<KEY_RING> \
  --project=<PROJECT_ID>
```

Record the key name.

### 2.6 Check the Workload Identity Pool

Each project should have a Workload Identity Pool named:

```text
azure-cip-identity-pool
```

List the pools:

```shell
gcloud iam workload-identity-pools list \
  --project=<PROJECT_ID> \
  --location=global
```

### 2.7 Check the Workload Identity Pool provider

Each project should have a provider named:

```text
azure-cip-oidc-provider
```

List the providers:

```shell
gcloud iam workload-identity-pools providers list \
  --project=<PROJECT_ID> \
  --location=global \
  --workload-identity-pool=azure-cip-identity-pool
```

The full provider resource name is used for Workload Identity Federation authentication.

### 2.8 Check the internal Airbyte dataset

Each BigQuery project requires a dataset named:

```text
airbyte_internal
```

Check whether it exists:

```shell
bq ls --project_id=<PROJECT_ID>
```

### 2.9 Check the custom role

> **Note:** The `Airbyte_workflow_IAM` custom role is required. The service's GitHub Actions identity must be bound to it (step 3.5), otherwise the deploy fails with `403` errors from Google Cloud IAM or Data Catalog (for example `Permission 'datacatalog.taxonomies.getIamPolicy' denied`).

Check whether the role exists:

```shell
gcloud iam roles describe Airbyte_workflow_IAM \
  --project=<PROJECT_ID>
```

If it exists, the response will look similar to:

```yaml
description: "Created on: 2025-09-24"
etag: BwZYx499999=
includedPermissions:
  - datacatalog.taxonomies.getIamPolicy
  - datacatalog.taxonomies.setIamPolicy
  - resourcemanager.projects.getIamPolicy
  - resourcemanager.projects.setIamPolicy
name: projects/<PROJECT_ID>/roles/Airbyte_workflow_IAM
stage: ALPHA
title: Airbyte Workflow IAM
```

If it does not exist, the command returns `NOT_FOUND`. Create it in step 3.4.

## 3. Create missing Google Cloud resources

Only create resources that are not already present.

### 3.1 Create the Workload Identity Pool

The preferred method is to use the existing script:

[create-gcp-workload-identity-pool.sh](https://github.com/DFE-Digital/teacher-services-analytics-cloud/blob/main/scripts/gcloud/create-gcp-workload-identity-pool.sh)

Alternatively, create it directly:

```shell
gcloud iam workload-identity-pools create "azure-cip-identity-pool" \
  --location="global" \
  --description="Azure CIP to GCP Workload Identity Pool" \
  --display-name="azure-cip-identity-pool" \
  --project=<PROJECT_ID>
```

### 3.2 Create the Workload Identity Pool provider

The preferred method is to use the existing script:

[create-gcp-workload-identity-pool-provider.sh](https://github.com/DFE-Digital/teacher-services-analytics-cloud/blob/main/scripts/gcloud/create-gcp-workload-identity-pool-provider.sh)

Alternatively, create it directly:

```shell
gcloud iam workload-identity-pools providers create-oidc \
  azure-cip-oidc-provider \
  --workload-identity-pool="azure-cip-identity-pool" \
  --issuer-uri="https://login.microsoftonline.com/9c7d9dd3-840c-4b3f-818e-552865082e16/v2.0" \
  --allowed-audiences="fb60f99c-7a34-4190-8149-302f77469936" \
  --location="global" \
  --attribute-mapping="google.subject=assertion.sub" \
  --project=<PROJECT_ID>
```

### 3.3 Create the internal Airbyte dataset

Create one `airbyte_internal` dataset per BigQuery project.

The dataset must:

- be located in `europe-west2`
- use the project Cloud KMS key
- apply a one-day default table expiry

```shell
bq --location=europe-west2 mk \
  --dataset \
  --default_kms_key=projects/<PROJECT_ID>/locations/europe-west2/keyRings/<KEY_RING>/cryptoKeys/<KEY> \
  --default_table_expiration=86400 \
  --description="Airbyte internal table - Only for Airbyte use" \
  <PROJECT_ID>:airbyte_internal
```

### 3.4 Create the custom IAM role

Skip this step if the role already exists (step 2.9).

The role ID is:

```text
Airbyte_workflow_IAM
```

Create it with:

```shell
gcloud iam roles create Airbyte_workflow_IAM \
  --project=<PROJECT_ID> \
  --title="Airbyte Workflow IAM" \
  --description="Created for the Airbyte workflow" \
  --permissions="resourcemanager.projects.getIamPolicy,resourcemanager.projects.setIamPolicy,datacatalog.taxonomies.getIamPolicy,datacatalog.taxonomies.setIamPolicy" \
  --stage=ALPHA
```

### 3.5 Add the custom role binding

This binding must be added for every service repository. It lets the service's GitHub Actions deploy set IAM policies on the taxonomy and project.

```shell
gcloud projects add-iam-policy-binding <PROJECT_ID> \
  --role="projects/<PROJECT_ID>/roles/Airbyte_workflow_IAM" \
  --member="principalSet://iam.googleapis.com/projects/<PROJECT_NUMBER>/locations/global/workloadIdentityPools/<WORKLOAD_IDENTITY_POOL>/attribute.repository/DFE-Digital/<REPOSITORY_NAME>"
```

Get the project number with:

```shell
gcloud projects describe <PROJECT_ID> --format='value(projectNumber)'
```

Use the same Workload Identity Pool that already holds the repository's other bindings. Those bindings grant these roles:

```text
BigQuery Data Owner
Cloud KMS Viewer
Data Catalog Viewer
Service Account Admin
```

Check the binding exists:

```shell
gcloud projects get-iam-policy <PROJECT_ID> \
  --flatten="bindings[].members" \
  --filter="bindings.role:Airbyte_workflow_IAM AND bindings.members:<REPOSITORY_NAME>" \
  --format="table(bindings.role, bindings.members)"
```

## 4. Create the Airbyte base resources

Each Kubernetes namespace has its own shared Airbyte base resources, including:

- Airbyte UI
- worker
- cron jobs
- supporting Airbyte services

Each consuming service then has its own Airbyte connection within the namespace workspace.

Ask the SD Infrastructure Operations team to do one of the following:

- create the Airbyte base resources for the namespace
- create a workspace in the existing namespace Airbyte deployment

The Airbyte infrastructure configuration is in:

[teacher-services-cloud/airbyte](https://github.com/DFE-Digital/teacher-services-cloud/tree/main/airbyte)

Once the workspace is available, record:

- the Airbyte server URL
- the workspace ID
- an application client ID
- an application client secret

## 5. Add the secrets to Azure Key Vault

Once the Airbyte workspace has been created, add the required secrets to the relevant Azure Key Vault.

Most services use the infrastructure Key Vault. For example:

- RTT production: `s189p01-rtt-pd-kv`
- ITTMS production: `s189p01-ittms-pd-inf-kv`

Keep one copy of each secret, in the infrastructure Key Vault. Terraform passes `AIRBYTE-CLIENT-ID` and `AIRBYTE-CLIENT-SECRET` to the application (step 12), so do not copy them into the application Key Vault. If that copy goes missing or out of date, the deploy job is discarded after one log line: nothing fails, but no policy tags are set.

Add the following secrets:

- `AIRBYTE-CLIENT-ID`
- `AIRBYTE-CLIENT-SECRET`
- `AIRBYTE-WORKSPACE-ID`
- `AIRBYTE-REPLICATION-PASSWORD`

The BigQuery service account is not a secret. The `dfe_analytics` module creates it, and step 8 passes it to the Airbyte module.

### `AIRBYTE-CLIENT-ID`

In the Airbyte UI, go to:

```text
Settings -> Applications -> Client ID
```

### `AIRBYTE-CLIENT-SECRET`

In the Airbyte UI, go to:

```text
Settings -> Applications -> Client Secret
```

### `AIRBYTE-WORKSPACE-ID`

Open the workspace in the Airbyte UI.

The workspace ID is the section of the URL immediately before `/settings`.

### `AIRBYTE-REPLICATION-PASSWORD`

Generate a password for the PostgreSQL replication user.

Follow the password standards used by the existing Airbyte-enabled services.

## 6. Configure PostgreSQL logical replication

> This change can trigger several database server restarts. Agree a deployment time with the service technical lead before merging it.

### 6.1 Add the Terraform variable

Add the following to `variables.tf`:

```hcl
variable "pg_airbyte_enabled" {
  type        = bool
  default     = false
  description = "Enable PostgreSQL logical replication for Airbyte"
}
```

### 6.2 Pass the setting to the PostgreSQL module

Update the service's PostgreSQL module:

```hcl
module "postgres" {
  source = "./vendor/modules/aks//aks/postgres"

  # Existing configuration...

  use_airbyte = var.pg_airbyte_enabled
}
```

### 6.3 Enable logical replication for the environment

Add the following to the environment's `env.tfvars.json`:

```json
{
  "pg_airbyte_enabled": true
}
```

Deploy this change and allow the PostgreSQL restarts to complete before enabling the Airbyte connection.

## 7. Add the Airbyte Terraform provider

Update `terraform.tf`.

Add the Airbyte provider to the existing `required_providers` block:

```hcl
terraform {
  required_version = "<existing version>" # keep the version the service already pins

  required_providers {
    # Existing providers...

    airbyte = {
      source  = "airbytehq/airbyte"
      version = "0.10.0"
    }
  }
}
```

Configure the provider:

```hcl
provider "airbyte" {
  server_url    = "${local.airbyte_server_url}/api/public/v1"
  client_id     = try(module.secrets.map.AIRBYTE-CLIENT-ID, "")
  client_secret = try(module.secrets.map.AIRBYTE-CLIENT-SECRET, "")
}
```

`local.airbyte_server_url` is defined in step 9. It is a local, rather than an inline string, because the provider, the Airbyte module and the application config all need the same URL.

Do not gate the credentials on `var.airbyte_enabled`. When `airbyte_enabled` changes from `true` to `false`, the Airbyte module is removed from the plan and Terraform must call the Airbyte API to delete the source, destination and connection. This only works if the provider still has valid credentials during that run. A gated provider receives empty credentials at that point and the destroy fails.

`try()` avoids the opposite problem. In environments where the Airbyte secrets have not been created, the lookup fails, `try()` returns `""`, and Terraform still plans and applies because no Airbyte resources need the provider.

> Remove Airbyte from an environment (set `airbyte_enabled` to `false` and apply) before deleting its Airbyte secrets from Key Vault.

> **Known gotcha:** many existing services still gate the credentials, for example `client_id = var.airbyte_enabled ? ... : ""`. With that pattern, destroying a review app or disabling Airbyte can fail because the provider has no credentials when it needs to delete the Airbyte resources. These services currently gate the provider and should be changed to the `try()` pattern above:
>
> - apply-for-qualified-teacher-status
> - apply-for-teacher-training
> - check-performance-data
> - claim-additional-payments-for-teaching
> - find-placement-schools
> - itt-mentor-services
> - npq-registration
> - publish-teacher-training
> - register-trainee-teachers
> - teaching-record-system
>
> `teacher-training-entitlement` and `register-early-career-teachers-public` already use `try()`.

If it is not already configured, add the Google provider:

```hcl
provider "google" {
  project = "<PROJECT_ID>"
}
```

Replace `<PROJECT_ID>` with the service's Google Cloud project ID.

## 8. Add the Airbyte module to Airbyte.tf

Add the Airbyte module to the service Terraform configuration.

Values marked with placeholders must be replaced with the values discovered in [step 2](#2-check-the-existing-google-cloud-resources). Services in the same Google Cloud project group share a taxonomy, policy tag, key ring and key, so check an existing service in the same group (for example its `airbyte.tf` or `dfe_analytics` module) and reuse its values rather than creating new ones.

This example is for a Rails service. For a .NET service see [.NET services](#net-services).

```hcl
module "airbyte" {
  source = "./vendor/modules/aks//aks/airbyte"

  count = var.airbyte_enabled ? 1 : 0

  environment           = local.environment
  azure_resource_prefix = var.azure_resource_prefix
  service_short         = var.service_short
  service_name          = var.service_name
  docker_image          = var.app_docker_image
  postgres_version      = var.postgres_version
  postgres_url          = module.postgres.url

  host_name     = module.postgres.host
  database_name = module.postgres.name

  workspace_id  = var.airbyte_enabled ? module.secrets.map.AIRBYTE-WORKSPACE-ID : null
  client_id     = var.airbyte_enabled ? module.secrets.map.AIRBYTE-CLIENT-ID : null
  client_secret = var.airbyte_enabled ? module.secrets.map.AIRBYTE-CLIENT-SECRET : null
  repl_password = var.airbyte_enabled ? module.secrets.map.AIRBYTE-REPLICATION-PASSWORD : null

  server_url = local.airbyte_server_url

  connection_status = var.connection_status

  cluster   = var.cluster
  namespace = var.namespace

  gcp_taxonomy_id   = "<TAXONOMY_ID>"
  gcp_policy_tag_id = "<POLICY_TAG_ID>"
  gcp_keyring       = "<KEY_RING>"
  gcp_key           = "<KEY>"

  config_map_ref = module.application_configuration.kubernetes_config_map_name
  secret_ref     = module.application_configuration.kubernetes_secret_name
  cpu            = module.cluster_data.configuration_map.cpu_min

  use_azure = var.deploy_azure_backing_services

  # Use these two inputs in every environment when the service account is created by module.dfe_analytics
  gcp_bq_sa         = try(module.dfe_analytics[0].service_account_email, null)
  gcp_bq_sa_enabled = var.enable_dfe_analytics_federated_auth
}
```

The provider block and some variable names may already exist or may be implemented differently in the service. Search the repository and follow the existing conventions where they differ. Common differences:

- The secrets module may be named `infrastructure_secrets` (for example when it is declared with `key_vault_short = "inf"`) rather than `secrets`. Use whichever module reads the Key Vault holding the Airbyte secrets.
- Services without `local.environment` should use `var.environment`. For review apps `var.environment` is `review-<PR number>`, so each review app gets its own dataset and Airbyte resources.
- If the service has no dev/test Airbyte workspace secrets in place, `airbyte_enabled` must stay `false` for that environment, otherwise Terraform fails reading the Key Vault.
- If `module.dfe_analytics` creates the service account, use `gcp_bq_sa` and `gcp_bq_sa_enabled` as above in every environment, not only review. `gcp_bq_sa_enabled` must be a value known at plan time. The email is not known until the service account is created, which happens in the same apply for a new review app and for any full destroy and rebuild. Without `gcp_bq_sa_enabled` the plan fails with `Invalid count argument`. Use `try()` because `module.dfe_analytics` usually has a `count`. The flag must be `true` exactly when that module exists, because a `true` flag with a null `gcp_bq_sa` fails the service account lookup.
- If the service account is not created by `module.dfe_analytics`, pass its email as `gcp_bq_sa` (for example from a secret) and leave `gcp_bq_sa_enabled` unset.
- The GCP values (`gcp_taxonomy_id`, `gcp_policy_tag_id`, `gcp_keyring`, `gcp_key`) are often already set on the `dfe_analytics` module. Move them into shared `locals` and reference them from both modules.

## 9. Add the Airbyte variables and locals to Airbyte.tf

Add the following variables:

```hcl
variable "airbyte_enabled" {
  type        = bool
  default     = false
  description = "Create the Airbyte source, destination and connection"
}

variable "connection_status" {
  type        = string
  default     = "inactive"
  description = "Airbyte connection status, either active or inactive"

  validation {
    condition     = contains(["active", "inactive"], var.connection_status)
    error_message = "connection_status must be either active or inactive."
  }
}
```

Add the required locals:

```hcl
locals {
  gcp_dataset_name = replace(
    "${var.service_short}_airbyte_${local.app_name_suffix}",
    "-",
    "_"
  )

  airbyte_server_url = "https://airbyte-${var.namespace}.${module.cluster_data.ingress_domain}"
}
```

Make sure the service's secrets module exposes the required Airbyte Key Vault secrets:

```hcl
module "secrets" {
  source = "./vendor/modules/aks//aks/secrets"

  azure_resource_prefix = var.azure_resource_prefix
  service_short         = var.service_short
  config_short          = var.config_short
}
```

## 10. Stream configuration (legacy, skip for new services)

New services do not need a stream configuration file. The module no longer uses the `connection_streams` input, and the streams are set up by the stream-update job (`rake dfe:analytics:airbyte_deploy_tasks` for Rails) using the DfE Analytics configuration.

Older services (apply-for-teacher-training, publish-teacher-training, find-placement-schools, itt-mentor-services, register-trainee-teachers) still pass `connection_streams` from an `airbyte_stream_config.json` file. It has no effect and can be removed along with the `connection_streams` local.

## 11. Add the application environment variables

Merge the following values into the service's application environment variables.

The exact implementation depends on how the service constructs its ConfigMap or environment variable map.

```hcl
{
  BIGQUERY_AIRBYTE_DATASET = var.airbyte_enabled
    ? local.gcp_dataset_name
    : null

  AIRBYTE_SERVER_URL = var.airbyte_enabled
    ? local.airbyte_server_url
    : null

  BIGQUERY_POLICY_TAGS = var.airbyte_enabled
    ? "{\"hidden\":\"projects/<PROJECT_ID>/locations/europe-west2/taxonomies/<TAXONOMY_ID>/policyTags/<POLICY_TAG_ID>\"}"
    : null

  # Optional. Only set by some services.
  AIRBYTE_INTERNAL_DATASET = var.airbyte_enabled
    ? "${local.gcp_dataset_name}_internal"
    : null
}
```

Replace:

- `<PROJECT_ID>`
- `<TAXONOMY_ID>`
- `<POLICY_TAG_ID>`

with the values for the target Google Cloud project.


## 12. Add the application secret variables

Merge the following into the service's secret environment variables, usually in application.tf:

```hcl
  secret_variables = merge({
    existing secrets
    existing secrets
    existing secrets
    existing secrets
    existing secrets
    existing secrets
    },
    {
      AIRBYTE_CLIENT_ID     = var.airbyte_enabled ? module.secrets.map.AIRBYTE-CLIENT-ID : null
      AIRBYTE_CLIENT_SECRET = var.airbyte_enabled ? module.secrets.map.AIRBYTE-CLIENT-SECRET : null
      AIRBYTE_CONFIGURATION = var.airbyte_enabled ? jsonencode({
        SOURCE_ID      = module.airbyte[0].airbyte_source_id
        DESTINATION_ID = module.airbyte[0].airbyte_destination_id
        CONNECTION_ID  = module.airbyte[0].airbyte_connection_id
      }) : null
  })
```

This gives the application the Airbyte credentials and resource IDs. Values set here override the same keys in the application Key Vault.

## 13. Enable Airbyte in the Rails application (Rails services only)

Enable it in `config/initializers/dfe_analytics.rb`. Terraform sets `BIGQUERY_AIRBYTE_DATASET` (step 11) only where Airbyte runs, so use it as the switch:

```ruby
# Lets the policy tag job tag hidden PII columns in the Airbyte dataset.
# Terraform sets BIGQUERY_AIRBYTE_DATASET only where Airbyte runs.
config.airbyte_enabled = ENV["BIGQUERY_AIRBYTE_DATASET"].present?
```

Do not use `Rails.env`. Some services run `RAILS_ENV=production` in every deployed environment.

In dfe-analytics 1.16.4 the flag does two things: the policy tag job skips tagging when it is off, and entity setup runs when it is on even if database events are off.

Database events still send the same rows to BigQuery unless you turn them off with `config.database_events_enabled = false`. Agree this with the analytics team.

> .NET services do not use this initializer. See [.NET services](#net-services).


## 14. Enable Airbyte

Add the following to the environment's `env.tfvars.json`:

```json
{
  "pg_airbyte_enabled": true,
  "airbyte_enabled": true,
  "connection_status": "active"
}
```

Deploy the environment.

Setting `airbyte_enabled` to `true` creates:

- the Airbyte source
- the Airbyte destination
- the Airbyte connection
- the PostgreSQL replication slot
- the Google Cloud service account
- the service-specific BigQuery dataset
- the associated Google Cloud resources managed by the Airbyte module

Setting `connection_status` to `active` enables the connection so that it can be tested and run from the Airbyte UI.

## 15. Validate the connection in the Airbyte UI

Use the Airbyte Loop document to find the correct Airbyte URL for the namespace.

In the Airbyte UI:

1. Open the relevant workspace.
2. Select the service connection.
3. Check that the source and destination are configured correctly.
4. Open the **Schema** tab.
5. Check that the expected tables are present.
6. Check that the required tables are selected.
7. Select **Sync now**.

If no application tables are selected:

1. Select the `airbyte_heartbeat` table.
2. Select **Sync now**.
3. Confirm that the sync completes successfully.

After the sync completes, confirm that:

- the connection is active
- the sync completed successfully
- the expected tables appear in BigQuery
- the BigQuery tables use the expected encryption key
- policy tags have been applied where required

## 16. Enable PostgreSQL monitoring

If the service uses Azure Database for PostgreSQL, enable database monitoring in the PostgreSQL Terraform module:

```hcl
module "postgres" {
  source = "./vendor/modules/aks//aks/postgres"

  # Existing configuration...

  azure_enable_monitoring = true
}
```

Depending on the service's existing infrastructure, this may require:

- an Azure Monitor resource
- a monitoring resource group
- diagnostic settings
- permissions for the monitoring workspace

Plan the Terraform changes before applying them and check whether enabling monitoring introduces any database changes or restarts.

## .NET services

The steps above use a Rails service as the example. A .NET service follows the same steps for Google Cloud, Key Vault secrets, PostgreSQL and the provider, with these differences.

Set these extra inputs on the Airbyte module:

| Input | Value | Notes |
| --- | --- | --- |
| `is_rails_application` | `false` | The module runs `rake dfe:analytics:airbyte_deploy_tasks` for Rails, so this must be turned off. |
| `is_dotnet_application` | `true` | Runs the .NET stream-update job instead. |
| `dotnet_application_directory` | For example `/Apps/TrsCli` or `/app` | The folder in the container image that holds the `dfe-analytics` directory. Check the service's Dockerfile. |
| `airbyte_sync_mode` | `incremental_deduped_history` | The default is `incremental_append`. Both existing .NET services use `incremental_deduped_history`. |
| `use_legacy_dotnet_shim` | `true` (default) or `false` | `true` runs `dfe-analytics/apply-config.sh`, which needs a shell in the image. `false` runs the `dfe-analytics` executable with `config apply --path dfe-analytics/db-config.json`. It needs no shell but needs a recent `DfeAnalytics.EFCore`. |
| `additional_policy_tags` | Map of alias to policy tag ID | Optional. TRS uses it for `sensitive_hidden`. |
| `skip_policy_tags` | `true` or `false` | Optional. Skips applying policy tags to BigQuery tables. |
| `gcp_dataset_internal` | For example `airbyte_internal` | Optional. Name of the internal Airbyte dataset. |

Use the `dfe-analytics-dotnet` library in the application and register it, for example `app.MapDfeAnalyticsDbConfiguration<YourDbContext>()` in teaching-record-system. Set the `DfeAnalytics__*` environment variables instead of the Rails `BIGQUERY_*` variables in step 11, and skip steps 12 and 13, because the .NET job does not use `AIRBYTE_CONFIGURATION` or the Rails initializer.

The container image must include the `dfe-analytics` directory (and `apply-config.sh` when `use_legacy_dotnet_shim` is `true`).

Examples: [teaching-record-system](https://github.com/DFE-Digital/teaching-record-system/blob/main/terraform/aks/airbyte.tf) and [check-performance-data](https://github.com/DFE-Digital/check-performance-data/blob/main/terraform/application/airbyte.tf).

> The .NET job receives the database connection string, Google credentials and Airbyte client secret as Kubernetes job arguments. They are visible in Terraform state and job metadata, so restrict access to both.

## Review apps

Review apps can run Airbyte so changes to it can be tested before a service rolls it out elsewhere. Examples: register-early-career-teachers-public and teacher-training-entitlement.

Set these in `config/terraform/application/config/review.tfvars.json` (or the service's equivalent), as booleans and not strings:

```json
{
  "pg_airbyte_enabled": true,
  "airbyte_enabled": true,
  "connection_status": "active"
}
```

Things to know:

- Each review app gets its own dataset, for example `<service_short>_airbyte_review_<PR number>`.
- The Airbyte database sometimes runs the setup job and fills the database before the app's migration job runs. `db:prepare` then replays every migration against tables that already exist and fails. Override the review app's migration command to `["exec", "rails", "db:schema:load", "db:migrate"]`.
- `db:schema:load` does not change enum types that already exist. If an earlier deploy half-migrated the database, delete the review app and redeploy, otherwise errors like a missing enum value remain.
- The stream-update job waits 60 seconds so migrations can create tables first. If it fails on a missing table (for example `relation "solid_queue_jobs" does not exist`), re-run the deploy.
- If the review app sets `create_bigquery_dataset` to `false`, the `dfe_analytics` module does not set the BigQuery and Workload Identity settings in the pod. Commands such as `DfE::Analytics::BigQueryApi.apply_policy_tags` then fail with a `ConfigurationError` listing the missing settings.
- Make sure the repository's Workload Identity Pool binding for `Airbyte_workflow_IAM` exists (step 3.5), otherwise the deploy fails with `403`.
- Use the `try()` provider pattern from step 7 so the review app can be deleted.
- With step 8, each review app grants its own `app-wif-<service_short>-<environment>` service account, so review apps do not depend on each other.
- Every review app with Airbyte adds a connection on the namespace's shared Airbyte server, plus a dataset and a service account, and its deploy depends on that server being up.

## Rollout order

Roll Airbyte out to one environment at a time. Some services set `pg_airbyte_enabled` without `airbyte_enabled`: logical replication is on but no connection exists. This is a valid state.

1. Set `pg_airbyte_enabled` to `true` and deploy in the agreed window. This can restart the PostgreSQL server several times.
2. Add the application environment variables and enable the Rails initializer for the environment.
3. Set `airbyte_enabled` to `true` and deploy. The connection is created inactive.
4. Set `connection_status` to `active`, deploy and validate in the Airbyte UI (step 15).

In tfvars files use JSON booleans (`true`, not `"true"`).

Before step 3 above, check that the environment's block in `config/queue.yml` has a Solid Queue dispatcher. A block that only has workers never runs scheduled retries or the job that sends events to BigQuery (`SendEvents`).

## Troubleshooting a sync

### Where the work happens

The `airbyte-stream-update` job only adds `DfE::Analytics::Jobs::AirbyteDeployJob` to the queue. The Solid Queue worker does the real work: it waits for migrations, refreshes the connection, starts the sync, waits for it to finish, and then sets the policy tags. If something fails, read the **worker** logs, not the job logs.

Only the worker needs Workload Identity. Web pods do not.

### Failures can be silent

- `AirbyteDeployJob` has `discard_on StandardError`, so a failure does not retry.
- The analytics jobs retry up to 5 times. While they retry, no failed rows appear in Solid Queue.

If a job seems stuck, look in the `solid_queue_scheduled_executions` table for jobs waiting to retry. Look for `Retrying` in the worker logs.

### Policy tags are not set

The tag job raises `PolicyTagError ... notFound` on the first table it cannot find. When this happened on staging, no tags were set at all. The usual cause is a table in `config/analytics_hidden_pii.yml` that is not synced. Every table in the hidden PII file must also be in `config/analytics.yml` and must not be in `config/analytics_blocklist.yml`.

To check the tags in BigQuery, count the columns that have a policy tag and compare the number with the hidden PII file:

```shell
bq show --schema --format=prettyjson <project>:<dataset>.<table>
```

### Run the checks by hand in a pod

> **Never do this in production.** Use a review app or staging only. A manual refresh starts a real sync, and a shell in a production pod can expose live data.

Use the **worker** pod. Web pods have no Google credentials.

1. Make sure your `kubectl` context points at the right cluster, then open a shell in the worker pod:

   ```shell
   kubectl get pods -n <namespace>
   kubectl exec -it -n <namespace> <worker-pod-name> -- sh
   ```

2. Open the Rails console:

   ```shell
   rails c
   ```

3. Check that Ruby has loaded the settings. Run these one at a time and look at each value:

   ```ruby
   DfE::Analytics.config.bigquery_airbyte_dataset
   DfE::Analytics.hidden_pii
   DfE::Analytics.config.bigquery_policy_tags
   ```

   If a value is empty, or you see `Skipping DfE::Analytics initialization` in the logs, the settings are missing from the pod. Fix that first.

4. Run the policy tag job by hand and read the error, if there is one:

   ```ruby
   DfE::Analytics::BigQueryApi.apply_policy_tags(
     DfE::Analytics.config.bigquery_airbyte_dataset,
     DfE::Analytics.hidden_pii,
     DfE::Analytics.config.bigquery_policy_tags
   )
   ```

To start a new sync before you check the tags, run this in the console. It starts a real sync:

```ruby
access_token = ::Services::Airbyte::AccessToken.call
::Services::Airbyte::ConnectionRefresh.call(access_token:)
```


### Review apps

- Every review app deploy runs `db:schema:load db:migrate`, which recreates the Solid Queue tables. A job added at that moment is lost. Do not push again and again while you test. Wait for the deploy to settle and then run the stream-update job again.
- With `create_bigquery_dataset` set to `false`, the sync can finish but the tag job fails with `ConfigurationError`. To test policy tags, set it to `true` in the review tfvars, or test on staging.

### Staging

Staging uses `db:prepare`, so the queue is not wiped. A policy tag failure does not fail the Terraform deploy, so check the worker logs after each deploy.

### The replication slot is missing

The sync fails with `Expected exactly one replication slot but found 0`.

The slot is created by the `airbyte-database-setup` Kubernetes job, not by a Terraform resource that tracks the slot. The job name comes from a hash of the SQL, so Terraform runs the job again only if the SQL changes or the job is missing from the cluster. If something drops the slot (the WAL monitor, a failover, or a restart of an in-cluster review database), `terraform apply` does not recreate it.

To recreate it:

1. Delete the completed job: `kubectl delete job -n <namespace> <service_short>-<environment>-ab-db-init-<hash>`.
2. Deploy again, or apply only the job with `-target=module.airbyte[0].kubernetes_job.airbyte-database-setup`. The SQL is safe to run again: it only creates what is missing.
3. Run `AirbyteDeployJob` again (see below). The stream-update job is not recreated if the image did not change.

On a review app with in-cluster Postgres, a pod restart can wipe the whole database, not only the slot. The deploy then fails with `Invalid stream found. The list of valid streams include: [airbyte_heartbeat]`, and migrations cannot run because they wait for the connection. Run `rails db:prepare` once in the web pod, then deploy again.

### `Invalid fields selected` after a column is dropped

The deploy fails on `airbyte_connection.connection` with `Invalid fields selected for stream <table>`.

The connection on the Airbyte server still selects a column that no longer exists. This happens when a refresh failed silently (see "Failures can be silent") after the column was removed from `config/analytics.yml`, and a later migration then dropped the column. Run `ConnectionRefresh` by hand (see "Run the checks by hand in a pod"), then deploy again.

### Checks take 30 minutes and then fail

Every source check logs `SOURCE CHECK: Failed` about 30 minutes after `SOURCE CHECK: Starting`, Airbyte disables the connection, and the next deploy fails with `504 Gateway Timeout` on `airbyte_connection.connection`.

The workload launcher may be stuck. Its pod stays `Running`, but its logs show only `PodSweeper` lines and no `LAUNCH` stages. Restart it:

```shell
kubectl rollout restart deploy/airbyte-<namespace>-workload-launcher -n <namespace>
```

Then deploy again so Terraform sets the connection back to `active`. A long stop can also cause the WAL monitor to drop the slot (see above).

### Run `AirbyteDeployJob` again

The old worker pod can take the job during a rollout and run it with the old image. If the worker logs have no `AirbyteDeployJob` lines after a deploy, or after you fix one of the problems above, add the job to the queue again from a web pod:

```shell
kubectl exec -n <namespace> <web-pod-name> -- bin/rails runner 'DfE::Analytics::Jobs::AirbyteDeployJob.perform_later'
```

## Troubleshooting commands

### List Workload Identity Pools

```shell
gcloud iam workload-identity-pools list \
  --project=<PROJECT_ID> \
  --location=global
```

### List providers in a Workload Identity Pool

```shell
gcloud iam workload-identity-pools providers list \
  --project=<PROJECT_ID> \
  --location=global \
  --workload-identity-pool=<WORKLOAD_IDENTITY_POOL>
```

### Describe a provider

```shell
gcloud iam workload-identity-pools providers describe \
  <PROVIDER_NAME> \
  --project=<PROJECT_ID> \
  --location=global \
  --workload-identity-pool=<WORKLOAD_IDENTITY_POOL>
```

### List the BigQuery datasets

```shell
bq ls --project_id=<PROJECT_ID>
```

### Describe the internal Airbyte dataset

```shell
bq show \
  --format=prettyjson \
  <PROJECT_ID>:airbyte_internal
```

### Check the custom role

```shell
gcloud iam roles describe Airbyte_workflow_IAM \
  --project=<PROJECT_ID>
```

### Check the active Google Cloud configuration

```shell
gcloud config list
```

### Check application-default credentials

```shell
gcloud auth application-default print-access-token
```