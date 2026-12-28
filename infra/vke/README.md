# VKE cluster for the multi-node campaign

Creates a Vultr Kubernetes Engine cluster with two node pools: `infra` (fixed, 1 node, label `role=infra`)
for Redis, kube-prometheus-stack, KEDA and Flagger, and `workers` (autoscaled 1-4, label `role=workers`)
for the NGS worker pods.

Requires Terraform >= 1.6, a Vultr API key in `VULTR_API_KEY` (never committed), the region id and a
Kubernetes version string from `https://api.vultr.com/v2/kubernetes/versions`.

    cp terraform.tfvars.example terraform.tfvars   # edit if needed
    terraform init
    terraform apply
    ./kubeconfig.sh                                # writes kubeconfig-mn-vke.yaml (git-ignored)
    export KUBECONFIG=$PWD/kubeconfig-mn-vke.yaml
    kubectl get nodes -o wide --show-labels

Destroy with `terraform destroy` when the campaign is over. The kubeconfig and state are git-ignored;
the state lives only on the lab machine.
