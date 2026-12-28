output "cluster_id" {
  value = vultr_kubernetes.mn.id
}

output "endpoint" {
  value = vultr_kubernetes.mn.endpoint
}

output "k8s_version" {
  value = vultr_kubernetes.mn.version
}
