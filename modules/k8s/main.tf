locals {
  master_ip  = cidrhost(var.network_cidr, 10)
  worker_ips = { for i in range(var.workers) : format("worker%02d", i + 1) => cidrhost(var.network_cidr, 11 + i) }
  lb_pool    = coalesce(var.lb_pool, cidrsubnet(var.network_cidr, 27 - tonumber(split("/", var.network_cidr)[1]), pow(2, 27 - tonumber(split("/", var.network_cidr)[1])) - 1))
  gateway_ip = cidrhost(local.lb_pool, 1)
  zone       = "${var.project_id}.${var.domain}"
  k8s_minor  = regex("^1\\.[0-9]+", var.kubernetes_version)
  k8s_patch  = length(split(".", var.kubernetes_version)) == 3 ? var.kubernetes_version : null
  crio_full  = coalesce(var.crio_version, local.k8s_minor)
  crio       = regex("^1\\.[0-9]+", local.crio_full)
  crio_patch = length(split(".", local.crio_full)) == 3 ? local.crio_full : null
  kubeconfig = coalesce(var.kubeconfig_path, "${path.root}/kubeconfig")
  join_token = "${random_string.token_id.result}.${random_string.token_secret.result}"
  ssh        = "ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10"

  common_files = [
    {
      path    = "/etc/yum.repos.d/kubernetes.repo"
      content = <<-EOT
        [kubernetes]
        name=Kubernetes ${local.k8s_minor}
        baseurl=https://pkgs.k8s.io/core:/stable:/v${local.k8s_minor}/rpm/
        enabled=1
        gpgcheck=1
        gpgkey=https://pkgs.k8s.io/core:/stable:/v${local.k8s_minor}/rpm/repodata/repomd.xml.key
      EOT
    },
    {
      path    = "/etc/yum.repos.d/cri-o.repo"
      content = <<-EOT
        [cri-o]
        name=CRI-O ${local.crio}
        baseurl=https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v${local.crio}/rpm/
        enabled=1
        gpgcheck=1
        gpgkey=https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v${local.crio}/rpm/repodata/repomd.xml.key
      EOT
    },
    {
      path        = "/usr/local/sbin/k8s-node-prep.sh"
      permissions = "0755"
      content = templatefile("${path.module}/files/node-prep.sh.tftpl", {
        k8s_pkg  = local.k8s_patch != null ? "-${local.k8s_patch}" : ""
        crio_pkg = local.crio_patch != null ? "-${local.crio_patch}" : ""
      })
    },
  ]
}

# Token kubeadm znany z góry -> workery dołączają bez przekazywania czegokolwiek między VM
resource "random_string" "token_id" {
  length  = 6
  special = false
  upper   = false
}

resource "random_string" "token_secret" {
  length  = 16
  special = false
  upper   = false
}

module "vms" {
  source = "../.."

  project_id          = var.project_id
  domain              = var.domain
  network_cidr        = var.network_cidr
  base_image          = var.base_image
  ssh_authorized_keys = var.ssh_authorized_keys
  rh_subscription     = var.rh_subscription
  root_password_hash  = var.root_password_hash

  dns_records = {
    "api"    = [local.master_ip]
    "*.apps" = [local.gateway_ip]
  }

  vms = merge(
    {
      master = {
        cpu         = var.master.cpu
        memory      = var.master.memory
        disk_gb     = var.master.disk_gb
        IPaddresses = [local.master_ip]
        write_files = concat(local.common_files, [
          {
            path = "/etc/kubernetes/lab/kubeadm-config.yaml"
            content = templatefile("${path.module}/files/kubeadm-config.yaml.tftpl", {
              token        = local.join_token
              ip           = local.master_ip
              fqdn         = "master.${local.zone}"
              api_fqdn     = "api.${local.zone}"
              pod_cidr     = var.pod_cidr
              service_cidr = var.service_cidr
              untaint      = var.workers == 0
              k8s_version  = local.k8s_patch
            })
          },
          {
            path = "/etc/kubernetes/lab/cilium-lb.yaml"
            content = templatefile("${path.module}/files/cilium-lb.yaml.tftpl", {
              lb_pool = local.lb_pool
            })
          },
          {
            path = "/etc/kubernetes/lab/gateway.yaml"
            content = templatefile("${path.module}/files/gateway.yaml.tftpl", {
              gateway_ip = local.gateway_ip
              apps       = "*.apps.${local.zone}"
            })
          },
          {
            path        = "/usr/local/sbin/k8s-master.sh"
            permissions = "0755"
            content = templatefile("${path.module}/files/master.sh.tftpl", {
              master_ip           = local.master_ip
              cilium_version      = var.cilium_version
              cilium_cli_version  = var.cilium_cli_version
              gateway_api_version = var.gateway_api_version
            })
          },
        ])
        runcmd = ["/usr/local/sbin/k8s-node-prep.sh", "/usr/local/sbin/k8s-master.sh"]
      }
    },
    {
      for name, ip in local.worker_ips : name => {
        cpu         = var.worker.cpu
        memory      = var.worker.memory
        disk_gb     = var.worker.disk_gb
        IPaddresses = [ip]
        write_files = concat(local.common_files, [
          {
            path        = "/usr/local/sbin/k8s-worker.sh"
            permissions = "0755"
            content = templatefile("${path.module}/files/worker.sh.tftpl", {
              master_ip = local.master_ip
              token     = local.join_token
            })
          },
        ])
        runcmd = ["/usr/local/sbin/k8s-node-prep.sh", "/usr/local/sbin/k8s-worker.sh"]
      }
    }
  )
}

# Czeka aż cloud-init zbuduje klaster (wszystkie węzły Ready, Cilium gotowy) i pobiera kubeconfig.
resource "terraform_data" "cluster" {
  triggers_replace = [for k, v in module.vms.vms : v.libvirt_domain]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      echo "Czekam na ssh mastera..."
      until ${local.ssh} root@${local.master_ip} true 2>/dev/null; do sleep 10; done
      ${local.ssh} root@${local.master_ip} 'cloud-init status --wait >/dev/null || { grep -vE "ci-info|SSH HOST KEY|^(ssh-|ecdsa-)|SHA256:|^<14>" /var/log/cloud-init-output.log | tail -30; exit 1; }'
      ${local.ssh} root@${local.master_ip} 'test -f /etc/kubernetes/lab/done || { grep -vE "ci-info|SSH HOST KEY|^(ssh-|ecdsa-)|SHA256:|^<14>" /var/log/cloud-init-output.log | tail -30; exit 1; }'
      echo "Czekam na ${var.workers + 1} węzłów Ready..."
      for i in $(seq 120); do
        ready=$(${local.ssh} root@${local.master_ip} 'kubectl get nodes --no-headers 2>/dev/null | grep -cw Ready || true')
        [ "$ready" -eq ${var.workers + 1} ] && break
        sleep 15
      done
      ${local.ssh} root@${local.master_ip} 'kubectl get nodes -o wide && cilium status --wait --wait-duration 10m | tail -20'
      [ "$ready" -eq ${var.workers + 1} ] || { echo "Nie wszystkie węzły są Ready"; exit 1; }
      ${local.ssh} root@${local.master_ip} cat /etc/kubernetes/admin.conf > ${local.kubeconfig}
      chmod 600 ${local.kubeconfig}
    EOT
  }
}
