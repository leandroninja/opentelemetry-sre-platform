output "cluster_name" {
  description = "Nome do cluster GKE criado"
  value       = google_container_cluster.sre_platform.name
}

output "cluster_endpoint" {
  description = "Endpoint do cluster GKE"
  value       = google_container_cluster.sre_platform.endpoint
  sensitive   = true
}

output "cluster_location" {
  description = "Zona onde o cluster foi criado"
  value       = google_container_cluster.sre_platform.location
}

output "otel_collector_sa_email" {
  description = "Email da service account do OTel Collector (para Workload Identity)"
  value       = google_service_account.otel_collector.email
}

output "datadog_secret_name" {
  description = "Nome do secret no Secret Manager com a Datadog API key"
  value       = google_secret_manager_secret.datadog_api_key.secret_id
}

output "kubeconfig_command" {
  description = "Comando para configurar o kubectl apontando pro cluster"
  value       = "gcloud container clusters get-credentials ${google_container_cluster.sre_platform.name} --zone ${google_container_cluster.sre_platform.location} --project ${var.project_id}"
}
