terraform {
  required_version = ">= 1.7.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.25"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 5.25"
    }
  }

  # backend GCS — state remoto pra não perder nada
  backend "gcs" {
    bucket = "sre-platform-tf-state"
    prefix = "opentelemetry-sre-platform"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

provider "google-beta" {
  project = var.project_id
  region  = var.region
}

# -------------------------------------------------------------------
# GKE Cluster
# -------------------------------------------------------------------
resource "google_container_cluster" "sre_platform" {
  name     = "${var.cluster_name}-${var.environment}"
  location = var.zone

  # removemos o node pool default pra usar um gerenciado separado
  # mais controle sobre upgrades e tamanho dos nodes
  remove_default_node_pool = true
  initial_node_count       = 1

  # habilita Workload Identity — permite pods acessarem APIs GCP sem service account key
  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  # habilita addons úteis
  addons_config {
    horizontal_pod_autoscaling {
      disabled = false
    }
    http_load_balancing {
      disabled = false
    }
    # GcePersistentDiskCsiDriver pra PVCs com ReadWriteOnce
    gce_persistent_disk_csi_driver_config {
      enabled = true
    }
  }

  # configuração de rede
  networking_mode = "VPC_NATIVE"
  network         = google_compute_network.sre_vpc.id
  subnetwork      = google_compute_subnetwork.sre_subnet.id

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  # segurança do cluster
  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  # logging e monitoring via GCP — complementa o OTel
  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
    managed_prometheus {
      enabled = false  # usando nosso próprio prometheus
    }
  }

  lifecycle {
    ignore_changes = [initial_node_count]
  }
}

# -------------------------------------------------------------------
# Node Pool principal
# -------------------------------------------------------------------
resource "google_container_node_pool" "main_nodes" {
  name       = "main-pool"
  location   = var.zone
  cluster    = google_container_cluster.sre_platform.name
  node_count = var.node_count

  # upgrades automáticos de node — janela de manutenção configurada abaixo
  management {
    auto_repair  = true
    auto_upgrade = true
  }

  upgrade_settings {
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type = var.machine_type
    disk_size_gb = 50
    disk_type    = "pd-ssd"

    # Workload Identity no node pool
    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    # labels pra identificar os nodes no Datadog
    labels = {
      team        = "platform-sre"
      environment = var.environment
    }

    # oauth scopes mínimos necessários
    oauth_scopes = [
      "https://www.googleapis.com/auth/cloud-platform",
      "https://www.googleapis.com/auth/logging.write",
      "https://www.googleapis.com/auth/monitoring",
    ]

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }
  }
}

# -------------------------------------------------------------------
# VPC e Subnet
# -------------------------------------------------------------------
resource "google_compute_network" "sre_vpc" {
  name                    = "sre-platform-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "sre_subnet" {
  name          = "sre-platform-subnet"
  ip_cidr_range = "10.0.0.0/24"
  region        = var.region
  network       = google_compute_network.sre_vpc.id

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.1.0.0/16"
  }

  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.2.0.0/20"
  }
}

# -------------------------------------------------------------------
# Workload Identity para o OTel Collector
# Permite que o collector acesse o GCP Secret Manager pra pegar o DD_API_KEY
# sem precisar de service account key (muito mais seguro)
# -------------------------------------------------------------------

# KSA (Kubernetes Service Account)
resource "kubernetes_service_account" "otel_collector" {
  metadata {
    name      = "otel-collector"
    namespace = "monitoring"
    annotations = {
      "iam.gke.io/gcp-service-account" = google_service_account.otel_collector.email
    }
  }
}

# GSA (Google Service Account)
resource "google_service_account" "otel_collector" {
  account_id   = "otel-collector-sa"
  display_name = "OTel Collector Service Account"
  description  = "SA para o OTel Collector acessar Secret Manager e Monitoring"
}

# binding KSA <-> GSA (Workload Identity)
resource "google_service_account_iam_binding" "otel_collector_wi" {
  service_account_id = google_service_account.otel_collector.name
  role               = "roles/iam.workloadIdentityUser"

  members = [
    "serviceAccount:${var.project_id}.svc.id.goog[monitoring/otel-collector]",
  ]
}

# permissão pra acessar secrets no Secret Manager
resource "google_project_iam_member" "otel_secret_accessor" {
  project = var.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.otel_collector.email}"
}

# -------------------------------------------------------------------
# Secret Manager — armazena o Datadog API Key
# -------------------------------------------------------------------
resource "google_secret_manager_secret" "datadog_api_key" {
  secret_id = "datadog-api-key"
  project   = var.project_id

  replication {
    auto {}
  }

  labels = {
    team        = "platform-sre"
    environment = var.environment
  }
}

# o valor real é setado fora do terraform (via gcloud ou console)
# resource "google_secret_manager_secret_version" "datadog_api_key_v1" {
#   secret      = google_secret_manager_secret.datadog_api_key.id
#   secret_data = var.datadog_api_key  # não commitar!
# }
