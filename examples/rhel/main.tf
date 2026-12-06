# Wariant 3: dowolna liczba VM z RHEL
module "rhel" {
  source = "../.."

  project_id   = "r9t"
  network_cidr = "10.40.1.0/24"
  base_image   = "rhel-9.6-x86_64-kvm.qcow2"

  ssh_authorized_keys = [trimspace(file("~/.ssh/id_rsa.pub"))]
  rh_subscription     = { username = var.rh_username, password = var.rh_password }

  vms = {
    vm01 = { cpu = 2, memory = 2048, IPaddresses = ["10.40.1.10"], disk_gb = 30, packages = ["vim-enhanced"] }
    vm02 = { cpu = 2, memory = 2048, IPaddresses = ["10.40.1.11"], disk_gb = 30 }
  }
}

variable "rh_username" { type = string }
variable "rh_password" {
  type      = string
  sensitive = true
}

output "vms" {
  value = module.rhel.vms
}
