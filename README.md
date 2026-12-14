# nextops-infra

Azure Infrastructure as Code (IaC) repository built with Terraform using the **child–parent module pattern** across `dev`, `qa`, and `prod` environments, paired with separate **Azure DevOps CI and CD pipelines** featuring OWASP/IaC security checks, cost estimation, and manual approval gates.

---

## Repository Structure

```text
nextops-infra/
├── module/                              # Reusable Terraform child modules
│   ├── azurerm_resourcegroup/           # Azure Resource Group (for_each)
│   ├── azurerm_vnet/                    # Azure Virtual Network (for_each)
│   ├── azurerm_subnet/                  # Azure Subnet (for_each)
│   └── azurerm_virtual_linux_machine/   # NIC + Ubuntu 22.04 Linux VM (for_each)
├── env/                                 # Environment parent configurations
│   ├── dev/                             # Development environment
│   ├── qa/                              # QA environment
│   └── prod/                            # Production environment
├── ci-pipeline.yml                      # Azure DevOps CI pipeline (Security, Init, Validate, Plan, Cost)
├── cd-pipeline.yml                      # Azure DevOps CD pipeline (Init, Plan, Manual Approval, Apply)
├── .gitignore
└── README.md
```

---

## Architecture & Concepts (Theory)

1. **Infrastructure as Code (IaC) & Idempotency:**
   Terraform manages cloud infrastructure declaratively (you define *what* the desired state is, not *how* to click/create it). Running `terraform apply` repeatedly produces the same end state without duplicating resources.
2. **Child–Parent Module Pattern:**
   - **Child Modules (`module/`):** Reusable blueprints for a single responsibility (Resource Group, VNet, Subnet, Linux VM). They do not store provider/backend config or environment values.
   - **Parent Modules (`env/dev`, `env/qa`, `env/prod`):** Environment-specific entry points that call child modules, pass `.tfvars` values, configure providers/state, and isolate `dev`, `qa`, and `prod` blast radiuses.
3. **Why `for_each` + `map(object({...}))` instead of `count`:**
   `count` indexes resources by number (`[0]`, `[1]`), so removing an item in the middle shifts indexes and recreates resources. `for_each` indexes by map key (`rg1`, `vnet1`, `vm1`) with strict `object({...})` type safety, making adds/removals safe and predictable.
4. **Terraform State & Remote Backend:**
   Terraform tracks deployed Azure resource IDs in a state file (`terraform.tfstate`). Local state works for learning, while production teams use a **Remote AzureRM Backend** (Azure Storage Blob) for state locking and team collaboration.
5. **Shift-Left Security (OWASP DevSecOps):**
   Instead of catching misconfigurations after deployment, `ci-pipeline.yml` runs security checks *before* `init`/`plan`/`apply`:
   - **Gitleaks:** Detects hardcoded secrets/credentials (OWASP A02/A07).
   - **Checkov & Trivy:** Detect cloud/IaC misconfigurations (OWASP A05 Security Misconfiguration, CIS Azure benchmarks) and vulnerabilities.
   - **TFLint & `terraform fmt`:** Enforce clean syntax and provider-specific rules.
6. **FinOps / Cost Estimation (Infracost):**
   Generates a monthly Azure cost breakdown during `terraform plan` (and posts it on PRs) so teams see cost impact before approving infrastructure changes.
7. **CI vs. CD Separation & Manual Approval Gate:**
   - **CI (`ci-pipeline.yml`):** Validates code, runs security scans, generates `tfplan`, and estimates cost on `feature` branches and PRs without modifying Azure.
   - **CD (`cd-pipeline.yml`):** Deploys to `dev`/`qa`/`prod` only after human review via `ManualValidation@0` and ADO Environment gates.

---

## Child Modules (`module/`)

| Module | Resources Created | Input Variable |
| --- | --- | --- |
| `azurerm_resourcegroup` | `azurerm_resource_group` | `var.rg` |
| `azurerm_vnet` | `azurerm_virtual_network` | `var.nextops-vnet` |
| `azurerm_subnet` | `azurerm_subnet` | `var.subnet` |
| `azurerm_virtual_linux_machine` | `data.azurerm_subnet`, `azurerm_network_interface`, `azurerm_linux_virtual_machine` | `var.vm` |

Dependency order in each environment's `main.tf`:
`module.rg` -> `module.vnet` -> `module.subnet` -> `module.vm`

---

## Environments (`env/`)

Each environment (`dev`, `qa`, `prod`) includes `provider.tf` (`hashicorp/azurerm ~> 3.0`), `main.tf`, `variable.tf`, and `terraform.tfvars`.

| Environment | Resource Group | VNet CIDR | Subnet CIDR | VM Size |
| --- | --- | --- | --- | --- |
| `dev` | `rg-nextops-dev` | `10.0.0.0/16` | `10.0.1.0/24` | `Standard_B1s` |
| `qa` | `rg-nextops-qa` | `10.1.0.0/16` | `10.1.1.0/24` | `Standard_B1s` |
| `prod` | `rg-nextops-prod` | `10.2.0.0/16` | `10.2.1.0/24` | `Standard_B2s` |

> **Security Note:** `.gitignore` excludes `*.tfvars`. Update the placeholder `admin_password` in `terraform.tfvars` locally (or pass secrets via `TF_VAR_*` / Azure Key Vault) before running `terraform apply`, and never commit real credentials to Git.

---

## Local Terraform Usage

Run commands from the target environment directory (for example, `env/dev`):

```powershell
cd env/dev
az login
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -var-file="terraform.tfvars" -out="tfplan"
terraform apply "tfplan"
```

---

## Azure DevOps CI/CD Pipelines

### 1. CI Pipeline (`ci-pipeline.yml`)

Triggered on pushes to `feature`, `feature/*`, `main`, and `develop` (and PRs for GitHub/Bitbucket; see Azure Repos note below).

| Stage | Purpose | Tools / Tasks |
| --- | --- | --- |
| `1. Security_Checks` | Format, lint, secret & OWASP IaC security hard gate | `terraform fmt`, **TFLint**, **Gitleaks**, **Checkov**, **Trivy** |
| `2. Terraform_Init` | Initialize providers and publish init artifact | `terraform init` |
| `3. Terraform_Validate` | Validate Terraform syntax and configuration | `terraform validate` |
| `4. Terraform_Plan_Cost` | Generate execution plan & monthly cost breakdown | `terraform plan`, **Infracost** (`infracost breakdown` + PR comment) |

If `Security_Checks` fails (`failOnSecurityFindings: true`), downstream stages do not run. Scan reports are still published as pipeline artifacts (`security-reports`) and Checkov JUnit results appear in the ADO **Tests** tab.

### 2. CD Pipeline (`cd-pipeline.yml`)

Manual / release deployment pipeline parameterized by `environment` (`dev`, `qa`, `prod`):

| Stage | Purpose |
| --- | --- |
| `1. CD_Terraform_Init` | Initialize Terraform providers |
| `2. CD_Terraform_Plan` | Generate `tfplan` and `tfplan.txt` for pre-approval review |
| `3. CD_Manual_Approval` | `ManualValidation@0` approval gate before deployment |
| `4. CD_Terraform_Apply` | `deployment` job (`environment: nextops-<env>`) applying saved `tfplan` |

---

## Azure DevOps Setup Checklist

1. **Service Connection:** Create an Azure Resource Manager service connection in ADO Project Settings (default parameter: `azure-service-connection`).
2. **Infracost API Key:** Add `INFRACOST_API_KEY` as a **secret** pipeline variable on `ci-pipeline.yml` to enable monthly cost estimation and PR comments.
3. **Azure Repos PR Trigger:** In Azure Repos Git, configure **Branch Policies -> Build Validation** on `main` and `develop` pointing to `ci-pipeline.yml` (YAML `pr:` triggers do not fire automatically on Azure Repos).
4. **ADO Environments:** Create environments `nextops-dev`, `nextops-qa`, and `nextops-prod` under **Pipelines -> Environments** if you want environment-level checks/approvals in addition to `ManualValidation@0`.
5. **Remote State (Recommended for Teams):** Add a `backend "azurerm" {}` block to each `env/<env>/provider.tf`, then run the pipelines with `useRemoteBackend: true` and your storage account parameters.
6. **Variables / Secrets:** Because `*.tfvars` files are gitignored, provide `terraform.tfvars` via ADO Secure Files or pass variables/secrets via ADO Variable Groups (`TF_VAR_*`).
