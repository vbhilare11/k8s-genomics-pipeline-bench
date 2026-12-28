variable "region" {
  description = "Vultr region id. Same region as niw-lab."
  type        = string
}

variable "k8s_version" {
  description = "VKE Kubernetes version string exactly as listed by the Vultr API."
  type        = string
}

variable "cluster_label" {
  type    = string
  default = "mn-vke"
}

variable "worker_plan" {
  description = "Vultr plan id for worker nodes."
  type        = string
  default     = "vc2-2c-4gb"
}

variable "worker_min" {
  type    = number
  default = 1
}

variable "worker_max" {
  type    = number
  default = 4
}

variable "infra_plan" {
  description = "Plan for the infra pool (Redis, Prometheus, KEDA, Flagger)."
  type        = string
  default     = "vc2-2c-4gb"
}
