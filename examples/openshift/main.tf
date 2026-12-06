# Wariant 2: OpenShift agent-based. topology: ha (3 master + N worker) | compact (3) | sno (1)
module "ocp" {
  source = "../../modules/openshift"

  project_id        = "oc1d"
  network_cidr      = "10.21.1.0/24" # mastery .10-.12, workery .100+, VIP api .5 / ingress .6
  topology          = "ha"
  openshift_version = "stable-4.21" # albo konkretna, np. "4.21.4"

  pull_secret         = var.pull_secret # np. TF_VAR_pull_secret="$(cat ~/.pull-secret.json)"
  ssh_authorized_keys = [trimspace(file("~/.ssh/id_rsa.pub"))]
}

variable "pull_secret" {
  type      = string
  sensitive = true
}

output "cluster" {
  value = {
    version    = module.ocp.openshift_version
    api        = module.ocp.api
    console    = module.ocp.console
    kubeconfig = module.ocp.kubeconfig
  }
}
