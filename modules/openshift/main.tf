locals {
  zone     = "${var.project_id}.${var.domain}"
  prefix   = tonumber(split("/", var.network_cidr)[1])
  gateway  = cidrhost(var.network_cidr, 1)
  sno      = var.topology == "sno"
  masters  = local.sno ? 1 : 3
  workers  = var.topology == "ha" ? var.workers : 0
  work_dir = abspath("${path.root}/.openshift")
  iso_path = "${var.iso_dir}/${var.project_id}/agent.x86_64.iso"

  master_defaults = {
    ha      = { cpu = 8, memory = 16384 }
    compact = { cpu = 12, memory = 32768 }
    sno     = { cpu = 8, memory = 32768 }
  }[var.topology]

  api_vip     = local.sno ? null : coalesce(var.api_vip, cidrhost(var.network_cidr, 5))
  ingress_vip = local.sno ? null : coalesce(var.ingress_vip, cidrhost(var.network_cidr, 6))

  nodes = merge(
    { for i in range(local.masters) : "controlplane${i}" => {
      role         = "master"
      ip           = cidrhost(var.network_cidr, 10 + i)
      cpu          = coalesce(var.master.cpu, local.master_defaults.cpu)
      memory       = coalesce(var.master.memory, local.master_defaults.memory)
      disk_gb      = var.master.disk_gb
      data_disk_gb = null
    } },
    { for i in range(local.workers) : "worker${i}" => {
      role         = "worker"
      ip           = cidrhost(var.network_cidr, 100 + i)
      cpu          = var.worker.cpu
      memory       = var.worker.memory
      disk_gb      = var.worker.disk_gb
      data_disk_gb = var.worker.data_disk_gb
    } },
  )

  # MAC wyliczany z IP (ta sama reguła co w module bazowym), przekazywany jawnie – agent-config musi go znać przed VM
  macs = { for n, v in local.nodes : n => lower(format("52:54:%02X:%02X:%02X:%02X", [for o in split(".", v.ip) : tonumber(o)]...)) }

  install_config = yamlencode({
    apiVersion   = "v1"
    baseDomain   = var.domain
    metadata     = { name = var.project_id }
    compute      = [{ architecture = "amd64", name = "worker", replicas = local.workers }]
    controlPlane = { architecture = "amd64", name = "master", replicas = local.masters }
    networking = {
      networkType    = "OVNKubernetes"
      clusterNetwork = [{ cidr = var.cluster_network, hostPrefix = 23 }]
      serviceNetwork = [var.service_network]
      machineNetwork = [{ cidr = var.network_cidr }]
    }
    # SNO nie może mieć platformy baremetal; nie potrzebuje też VIP ani load balancera
    platform = local.sno ? { none = {} } : {
      baremetal = { apiVIPs = [local.api_vip], ingressVIPs = [local.ingress_vip] }
    }
    pullSecret = var.pull_secret
    sshKey     = join("\n", var.ssh_authorized_keys)
  })

  agent_config = yamlencode({
    apiVersion   = "v1beta1"
    kind         = "AgentConfig"
    metadata     = { name = var.project_id }
    rendezvousIP = local.nodes["controlplane0"].ip
    hosts = [for n, v in local.nodes : {
      hostname        = n
      role            = v.role
      interfaces      = [{ name = var.interface_name, macAddress = local.macs[n] }]
      rootDeviceHints = { deviceName = "/dev/sda" }
      networkConfig = {
        interfaces = [{
          name          = var.interface_name
          type          = "ethernet"
          state         = "up"
          "mac-address" = local.macs[n]
          ipv4 = {
            enabled = true
            dhcp    = false
            address = [{ ip = v.ip, "prefix-length" = local.prefix }]
          }
        }]
        "dns-resolver" = { config = { server = [local.gateway] } }
        routes = { config = [{
          destination          = "0.0.0.0/0"
          "next-hop-address"   = local.gateway
          "next-hop-interface" = var.interface_name
        }] }
      }
    }]
  })

  dns_records = local.sno ? {
    "api"     = [local.nodes["controlplane0"].ip]
    "api-int" = [local.nodes["controlplane0"].ip]
    "*.apps"  = [local.nodes["controlplane0"].ip]
    } : {
    "api"     = [local.api_vip]
    "api-int" = [local.api_vip]
    "*.apps"  = [local.ingress_vip]
  }
}

# --- ISO agenta --------------------------------------------------------------
# Pliki trafiają do .openshift/src (local_sensitive_file – pull-secret nie ląduje w logu),
# a openshift-install dostaje kopię w .openshift/install (konsumuje i kasuje pliki wejściowe).

resource "local_sensitive_file" "install_config" {
  filename        = "${local.work_dir}/src/install-config.yaml"
  content         = local.install_config
  file_permission = "0600"
}

resource "local_sensitive_file" "agent_config" {
  filename        = "${local.work_dir}/src/agent-config.yaml"
  content         = local.agent_config
  file_permission = "0600"
}

resource "terraform_data" "iso" {
  triggers_replace = [
    sha256(local.install_config),
    sha256(local.agent_config),
    coalesce(var.openshift_install, var.openshift_version),
    var.extra_manifests_dir == null ? "" : join(",", [for f in fileset(var.extra_manifests_dir, "**") : filesha256("${var.extra_manifests_dir}/${f}")]),
  ]

  input = {
    iso      = local.iso_path
    work_dir = local.work_dir
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      W=${local.work_dir}/install
      rm -rf "$W" ${local.work_dir}/bin && mkdir -p "$W"
      cp ${local.work_dir}/src/install-config.yaml ${local.work_dir}/src/agent-config.yaml "$W"/
      %{if var.extra_manifests_dir != null~}
      mkdir -p "$W/openshift" && cp -r ${abspath(var.extra_manifests_dir)}/. "$W/openshift/"
      %{endif~}
%{if var.openshift_install == null~}
      # rozwiązanie kanału na wersję i pobranie instalatora + oc (cache współdzielony przez projekty)
      V=$(curl -fsSL ${var.openshift_mirror}/${var.openshift_version}/release.txt | awk '/^Name:/ && !v {v=$2} END {print v}')
      [ -n "$V" ] || { echo "Nie znaleziono wersji ${var.openshift_version} na mirrorze"; exit 1; }
      C=/var/cache/openshift-install/$V
      if [ ! -x "$C/openshift-install" ]; then
        mkdir -p "$C.tmp"
        curl -fsSL ${var.openshift_mirror}/$V/openshift-install-linux.tar.gz | tar xz -C "$C.tmp" openshift-install
        curl -fsSL ${var.openshift_mirror}/$V/openshift-client-linux.tar.gz | tar xz -C "$C.tmp" oc kubectl
        rm -rf "$C" && mv "$C.tmp" "$C"
      fi
      ln -sfn "$C" ${local.work_dir}/bin
%{else~}
      mkdir -p ${local.work_dir}/bin && ln -sfn "$(command -v ${var.openshift_install})" ${local.work_dir}/bin/openshift-install
%{endif~}
      ${local.work_dir}/bin/openshift-install version | tee ${local.work_dir}/version.txt
      ${local.work_dir}/bin/openshift-install agent create image --dir "$W" --log-level warn
      install -D -m 0644 "$W/agent.x86_64.iso" ${local.iso_path}
      rm -f "$W/agent.x86_64.iso"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "rm -f ${self.output.iso}"
  }

  depends_on = [local_sensitive_file.install_config, local_sensitive_file.agent_config]
}

# --- VM -------------------------------------------------------------------------

module "vms" {
  source = "../.."

  project_id   = var.project_id
  domain       = var.domain
  network_cidr = var.network_cidr
  base_image   = null
  dns_records  = local.dns_records

  vms = {
    for n, v in local.nodes : n => {
      cpu             = v.cpu
      memory          = v.memory
      IPaddresses     = [v.ip]
      mac             = local.macs[n]
      disk_gb         = v.disk_gb
      cloud_init      = false
      iso             = terraform_data.iso.output.iso # zależność: VM powstają po ISO; nowe ISO = nowe, puste dyski
      additional_disk = v.data_disk_gb != null ? { size_gb = v.data_disk_gb } : null
    }
  }
}

# --- instalacja -------------------------------------------------------------------

resource "terraform_data" "install" {
  triggers_replace = [terraform_data.iso.id, [for k, v in module.vms.vms : v.libvirt_domain]]

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      set -euo pipefail
      W=${local.work_dir}/install
      ${local.work_dir}/bin/openshift-install agent wait-for bootstrap-complete --dir "$W" --log-level info
      # install-complete ma własny timeout; przy wolnym hoście ponawiamy
      for i in 1 2 3; do
        ${local.work_dir}/bin/openshift-install agent wait-for install-complete --dir "$W" --log-level info && exit 0
        echo "install-complete: próba $i nieudana, ponawiam"
      done
      exit 1
    EOT
  }

  depends_on = [module.vms]
}
