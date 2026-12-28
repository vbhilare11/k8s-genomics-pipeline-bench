resource "vultr_kubernetes" "mn" {
  region  = var.region
  label   = var.cluster_label
  version = var.k8s_version

  # Pool 1: infra. Fixed size 1. Holds Redis, kube-prometheus-stack, KEDA, Flagger.
  node_pools {
    node_quantity = 1
    plan          = var.infra_plan
    label         = "infra"
    auto_scaler   = false
  }
}

# Pool 2: workers. Autoscaled by the VKE cluster autoscaler between worker_min and worker_max.
resource "vultr_kubernetes_node_pools" "workers" {
  cluster_id    = vultr_kubernetes.mn.id
  node_quantity = var.worker_min
  plan          = var.worker_plan
  label         = "workers"
  auto_scaler   = true
  min_nodes     = var.worker_min
  max_nodes     = var.worker_max
}
