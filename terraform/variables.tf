variable "project_id" {
  description = "ID do projeto GCP"
  type        = string
}

variable "region" {
  description = "Região GCP para os recursos"
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "Zona GCP para o cluster GKE"
  type        = string
  default     = "us-central1-a"
}

variable "environment" {
  description = "Nome do ambiente (development, staging, production)"
  type        = string
  default     = "production"

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "environment deve ser: development, staging ou production"
  }
}

variable "cluster_name" {
  description = "Nome base do cluster GKE"
  type        = string
  default     = "sre-platform"
}

variable "machine_type" {
  description = "Tipo de máquina para os nodes do GKE"
  type        = string
  default     = "e2-standard-2"
}

variable "node_count" {
  description = "Número de nodes no pool principal"
  type        = number
  default     = 2

  validation {
    condition     = var.node_count >= 1 && var.node_count <= 10
    error_message = "node_count deve ser entre 1 e 10"
  }
}
