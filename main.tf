provider "libvirt" {
  uri = "qemu:///system"
}

provider "dns" {
  update {
    server        = "192.168.1.58"
    key_name      = "tsig-key."
    key_algorithm = "hmac-sha256"
    key_secret    = "REDACTED-TSIG-SECRET"
  }
}


locals {
  network_name        = format("tf--%s_%s", var.project_id, replace(replace(var.network_cidr, ".", "-"), "/","--"))
  network_bridge      = format("tf--%s", var.project_id)
  network_domain      = format("%s.%s", var.project_id, var.domain)
  pool_name           = format("tf--%s", var.project_id)
  pool_path           = format("/var/lib/libvirt/images/%s", var.project_id)
}

resource "libvirt_network" "network" {
  name      = local.network_name
  autostart = true
  mode      = "route"
  bridge    = local.network_bridge
  domain    = local.network_domain
  addresses = [var.network_cidr]
  dns {
    enabled = true
    forwarders {
      address = "192.168.1.58"
    }
  }
  dhcp {
    enabled = true
  }
}

data "template_file" "cloudinit_cfg_file" {
  for_each  = { for k, v in var.vms : k => v if v.cloud_init == true }
  template = file("${path.module}/cloud-init/config.cfg")
  vars = {
    hostname = format("%s.%s.%s", each.key, var.project_id, var.domain)
    fqdn = format("%s.%s.%s", each.key, var.project_id, var.domain)
    ip   = each.value.IPaddresses[0]
    mask = var.network_mask
    gw   = var.network_gateway
  }
}

resource "libvirt_pool" "pool" {
  name = local.pool_name
  type = "dir"
  target {
    path = local.pool_path
  }
}

resource "libvirt_cloudinit_disk" "cloudinit_disk" {
  for_each       = { for k, v in var.vms : k => v if v.cloud_init == true }
  name           = format("tf--%s_%s-seed.iso", var.project_id, each.key)
  user_data      = data.template_file.cloudinit_cfg_file[each.key].rendered
  pool           = libvirt_pool.pool.name
}

resource "libvirt_volume" "volume" {
  for_each   = var.vms
  name       = format("tf--%s_%s-boot.gcow2", var.project_id, each.key)
  pool       = libvirt_pool.pool.name
  source     = try(var.base_image != null ? format("/var/lib/libvirt/templates/%s", var.base_image) : format("/var/lib/libvirt/templates/%s", each.value.base_image), null)
  format     = "qcow2"
  size       = try(var.base_image != null ? null : (lookup(each.value, "base_image", null) != null ? null : 128849018880), 128849018880)
}

resource "libvirt_volume" "additional_volume" {
  for_each   = { for k, v in var.vms : k => v if length(try(v.additional_disk, [])) > 0 }
  name       = format("tf--%s_%s-%s.gcow2", var.project_id, each.key, each.value.additional_disk.name)
  pool       = libvirt_pool.pool.name
  format     = "qcow2"
  size       = 128849018880
}

resource "libvirt_domain" "domain_master" {
  for_each  = var.vms
  name      = format("tf--%s_%s_ip_%s", var.project_id, each.key, replace(each.value.IPaddresses[0], ".", "-"))
  memory    = each.value.memory
  vcpu      = each.value.cpu
  autostart = false
  arch      = "x86_64"
  cmdline   = []
  emulator  = "/usr/libexec/qemu-kvm"

  boot_device {
    dev = ["hd"]
  }

  cloudinit = each.value.cloud_init ? libvirt_cloudinit_disk.cloudinit_disk[each.key].id : null

  network_interface {
    network_id     = libvirt_network.network.id
    network_name   = libvirt_network.network.name
    addresses      = each.value.IPaddresses
    wait_for_lease = false
    hostname       = format("%s.%s.%s", each.key, var.project_id, var.domain)
    mac            = format(
                       "52:54:%s:%s:%s:%s",
                       upper(format("%02x", tonumber(split(".", each.value.IPaddresses[0])[0]))),
                       upper(format("%02x", tonumber(split(".", each.value.IPaddresses[0])[1]))),
                       upper(format("%02x", tonumber(split(".", each.value.IPaddresses[0])[2]))),
                       upper(format("%02x", tonumber(split(".", each.value.IPaddresses[0])[3])))
                     )
  }


  disk {
    volume_id = libvirt_volume.volume[each.key].id
    scsi      = "true"
    wwn       = "05${substr(sha256(format("%s.%s.%s", each.key, var.project_id, var.domain)), 1, 14)}"
  }

  dynamic "disk" {
    for_each = contains(keys(libvirt_volume.additional_volume), each.key) ? [libvirt_volume.additional_volume[each.key]] : []
    content {
      volume_id = disk.value.id
      scsi      = true
      wwn       = "15${substr(sha256(format("%s.%s.%s", each.key, var.project_id, var.domain)), 1, 14)}"
  }
}

  console {
    type        = "pty"
    target_type = "virtio"
    target_port = "0"
  }

  graphics {
    type        = "vnc"
    listen_type = "address"
  }

  video {
    type = "vga"
  }

  xml {
    xslt = file("${path.module}/set-cpu-mode.xsl")
  }

}

resource "null_resource" "redhat" {
  triggers = {
    domain_id  = join(",", values(libvirt_domain.domain_master)[*].name)
  }
  provisioner "local-exec" {
    command = "sleep 60; ansible -T 120 -i inv redhat_subscription  -m redhat_subscription -a \"state=present  username=$RHU password=$RHP auto_attach=true\""
    on_failure = continue

  }

}

resource "null_resource" "bind" {
  provisioner "local-exec" {
    working_dir = "${path.module}"
    command     = "ansible-playbook bind9-update-playbook.yaml --extra-vars domain=$DOMAIN"
    environment = {
      DOMAIN    = local.network_domain
    }
    on_failure  = continue
  }

}

resource "dns_a_record_set" "gateway" {
  zone      = format("%s.", local.network_domain)
  name      = "xeon"
  addresses = [var.network_gateway]
  ttl = 300
  depends_on = [
    null_resource.bind
  ]
}

resource "dns_a_record_set" "vms" {
  for_each  = var.vms
  zone      = format("%s.", local.network_domain)
  name      = each.key
  addresses = each.value.IPaddresses
  ttl = 300
  depends_on = [
    null_resource.bind
  ]
}

resource "dns_a_record_set" "dns_records" {
  for_each  = var.dns_records
  zone      = format("%s.", local.network_domain)
  name      = each.key
  addresses = each.value
  ttl = 300
  depends_on = [
    null_resource.bind
  ]
}

terraform {
  required_version = ">= 0.12"
}
