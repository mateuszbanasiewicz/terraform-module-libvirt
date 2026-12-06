# Wariant 1: Kubernetes (kubeadm) + Cilium + Gateway API, 1 master + N workerów
module "k8s" {
  source = "../../modules/k8s"

  project_id         = "k1d"
  network_cidr       = "10.41.1.0/24" # master .10, workery .11+, pula LB: ostatnia /27
  workers            = 2
  kubernetes_version = "1.36" # albo dokładnie, np. "1.35.10"

  ssh_authorized_keys = [trimspace(file("~/.ssh/id_rsa.pub"))]
  rh_subscription     = { username = var.rh_username, password = var.rh_password }
}

variable "rh_username" { type = string }
variable "rh_password" {
  type      = string
  sensitive = true
}

output "cluster" {
  value = {
    api        = module.k8s.api
    kubeconfig = module.k8s.kubeconfig
    gateway    = module.k8s.gateway
    versions   = module.k8s.versions
  }
}
