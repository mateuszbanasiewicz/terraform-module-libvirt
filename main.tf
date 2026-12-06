locals {
  network_domain  = "${var.project_id}.${var.domain}"
  network_name    = format("tf--%s_%s", var.project_id, replace(replace(var.network_cidr, ".", "-"), "/", "--"))
  network_gateway = coalesce(var.network_gateway, cidrhost(var.network_cidr, 1))
  prefix_length   = split("/", var.network_cidr)[1]

  vms = {
    for name, vm in var.vms : name => merge(vm, {
      fqdn = "${name}.${local.network_domain}"
      ip   = vm.IPaddresses[0]
      # MAC wyliczany z IP: 10.21.1.10 -> 52:54:0A:15:01:0A
      mac         = upper(coalesce(vm.mac, format("52:54:%02X:%02X:%02X:%02X", [for o in split(".", vm.IPaddresses[0]) : tonumber(o)]...)))
      base_image  = try(coalesce(vm.base_image, var.base_image), null)
      domain_name = format("tf--%s_%s_ip_%s", var.project_id, name, replace(vm.IPaddresses[0], ".", "-"))
      wwn_seed    = substr(sha256("${name}.${local.network_domain}"), 1, 14)
    })
  }

  # obrazy używane jako baza dla nakładek (VM z obrazem i disk_gb)
  base_images = toset([for v in local.vms : v.base_image if v.base_image != null && v.disk_gb != null])

  user_data = {
    for name, vm in local.vms : name => join("\n", ["#cloud-config", yamlencode(merge(
      {
        preserve_hostname = false
        hostname          = name
        fqdn              = vm.fqdn
        disable_root      = false
        ssh_pwauth        = var.root_password_hash != null
        users = [merge(
          { name = "root", lock_passwd = var.root_password_hash == null, ssh_authorized_keys = var.ssh_authorized_keys },
          var.root_password_hash != null ? { hashed_passwd = var.root_password_hash } : {}
        )]
        # bez /etc/cloud/cloud-init.disabled: moduły per-instance i tak nie uruchomią się ponownie,
        # a znacznik psuje "cloud-init status --wait", na którym czekają wrappery
        runcmd = concat(["systemctl enable --now qemu-guest-agent"], vm.runcmd)
      },
      var.rh_subscription != null ? { rh_subscription = var.rh_subscription } : {},
      length(vm.packages) > 0 ? { packages = vm.packages } : {},
      length(vm.write_files) > 0 ? { write_files = vm.write_files } : {},
    ))])
  }
}

# --- sieć i pula ---------------------------------------------------------

resource "libvirt_network" "network" {
  name      = local.network_name
  autostart = true
  mode      = "route"
  bridge    = "tf--${var.project_id}"
  domain    = local.network_domain
  addresses = [var.network_cidr]

  dns {
    enabled = true
    forwarders {
      address = var.dns_forwarder
    }
    dynamic "hosts" {
      for_each = var.network_dns_hosts
      content {
        hostname = hosts.key
        ip       = hosts.value
      }
    }
  }

  dhcp {
    enabled = true
  }
}

resource "libvirt_pool" "pool" {
  name = "tf--${var.project_id}"
  type = "dir"
  target {
    path = "${var.images_dir}/${var.project_id}"
  }

  lifecycle {
    # pule z providera 0.7.x mają ścieżkę w przestarzałym atrybucie "path" – bez tego 0.8.x chce
    # odtworzyć pulę (razem z dyskami VM). Ścieżka wynika z project_id, więc nigdy się nie zmienia.
    ignore_changes = [path, target]
  }
}

# --- dyski ---------------------------------------------------------------

resource "libvirt_volume" "base" {
  for_each = local.base_images

  name   = format("tf--%s_base-%s", var.project_id, each.key)
  pool   = libvirt_pool.pool.name
  format = "qcow2"
  source = "${var.templates_dir}/${each.key}"
}

resource "libvirt_volume" "boot" {
  for_each = local.vms

  name   = format("tf--%s_%s-boot.%s", var.project_id, each.key, var.disk_suffix)
  pool   = libvirt_pool.pool.name
  format = "qcow2"

  # obraz + disk_gb  -> nakładka na wspólnej bazie (cloud-init growpart powiększa /)
  # obraz bez disk_gb -> pełna kopia obrazu (zachowanie 1.x)
  # bez obrazu        -> pusty dysk (instalacja z ISO)
  base_volume_id = each.value.base_image != null && each.value.disk_gb != null ? libvirt_volume.base[each.value.base_image].id : null
  source         = each.value.base_image != null && each.value.disk_gb == null ? "${var.templates_dir}/${each.value.base_image}" : null
  size = (
    each.value.base_image == null ? coalesce(each.value.disk_gb, var.empty_boot_disk_size_gb) * 1024 * 1024 * 1024 :
    each.value.disk_gb != null ? each.value.disk_gb * 1024 * 1024 * 1024 : null
  )

  lifecycle {
    replace_triggered_by = [terraform_data.install_media[each.key]]
  }
}

# Nowe ISO instalacyjne (np. przebudowane przez moduł openshift) = nowy, pusty dysk systemowy.
# Bez tego VM odtworzona z nowym ISO wstałaby ze starej instalacji na dysku.
resource "terraform_data" "install_media" {
  for_each = local.vms
  input    = each.value.iso
}

resource "libvirt_volume" "additional" {
  for_each = { for k, v in local.vms : k => v if v.additional_disk != null }

  name   = format("tf--%s_%s-%s.%s", var.project_id, each.key, each.value.additional_disk.name, var.disk_suffix)
  pool   = libvirt_pool.pool.name
  format = "qcow2"
  size   = each.value.additional_disk.size_gb * 1024 * 1024 * 1024
}

resource "libvirt_cloudinit_disk" "seed" {
  for_each = { for k, v in local.vms : k => v if v.cloud_init }

  name      = format("tf--%s_%s-seed.iso", var.project_id, each.key)
  pool      = libvirt_pool.pool.name
  user_data = local.user_data[each.key]

  # statyczne IP przez cloud-init (dopasowanie po MAC – niezależne od nazwy interfejsu)
  network_config = templatefile("${path.module}/cloud-init/network-config.yaml.tftpl", {
    mac     = lower(each.value.mac)
    ip      = each.value.ip
    prefix  = local.prefix_length
    gateway = local.network_gateway
    domain  = local.network_domain
  })

  lifecycle {
    # cloud-init działa tylko przy pierwszym starcie – zmiana szablonu nie rusza istniejących VM.
    # Nowy cloud-config na istniejącej VM: terraform apply -replace='module.X.libvirt_cloudinit_disk.seed["nazwa"]'
    ignore_changes = [user_data, network_config, meta_data]
  }
}

# --- VM ------------------------------------------------------------------

resource "libvirt_domain" "vm" {
  for_each = local.vms

  name      = each.value.domain_name
  memory    = each.value.memory
  vcpu      = each.value.cpu
  autostart = false
  arch      = "x86_64"
  emulator  = "/usr/libexec/qemu-kvm"
  cmdline   = []

  # pusty dysk nie startuje -> BIOS przechodzi do CD-ROM; po instalacji system wstaje z dysku
  boot_device {
    dev = each.value.iso != null ? ["hd", "cdrom"] : ["hd"]
  }

  cloudinit = each.value.cloud_init ? libvirt_cloudinit_disk.seed[each.key].id : null

  network_interface {
    network_id     = libvirt_network.network.id
    addresses      = each.value.IPaddresses
    hostname       = each.value.fqdn
    mac            = each.value.mac
    wait_for_lease = false
  }

  disk {
    volume_id = libvirt_volume.boot[each.key].id
    scsi      = true
    wwn       = "05${each.value.wwn_seed}"
  }

  dynamic "disk" {
    for_each = each.value.additional_disk != null ? [libvirt_volume.additional[each.key].id] : []
    content {
      volume_id = disk.value
      scsi      = true
      wwn       = "15${each.value.wwn_seed}"
    }
  }

  dynamic "disk" {
    for_each = each.value.iso != null ? [each.value.iso] : []
    content {
      file = disk.value # *.iso -> provider tworzy urządzenie cdrom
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

  dynamic "xml" {
    for_each = var.cpu_model != null ? [var.cpu_model] : []
    content {
      xslt = templatefile("${path.module}/set-cpu-mode.xsl.tftpl", { model = xml.value })
    }
  }

  lifecycle {
    # addresses: provider ich nie odczytuje (wieczny diff); służą tylko do rezerwacji DHCP przy tworzeniu
    # type/console/graphics: środowiska z modułu 1.0.x (provider 0.7.x) mają inne wartości,
    # a każda zmiana tych pól wymusza odtworzenie VM. Moduł ich nie zmienia, więc są ignorowane.
    # running: włączanie/wyłączanie VM zostaje po stronie virsh – apply nie startuje wyłączonych maszyn.
    ignore_changes = [disk[0].wwn, network_interface[0].addresses, type, console, graphics, running]
  }
}

# Wyrejestrowanie z Red Hat przy destroy (inaczej w portalu zostają martwe systemy)
resource "terraform_data" "rh_unregister" {
  for_each = var.rh_subscription != null ? { for k, v in local.vms : k => v if v.cloud_init && v.base_image != null } : {}

  input = { ip = each.value.ip }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue
    command    = "timeout 60 ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 root@${self.input.ip} subscription-manager unregister"
  }

  depends_on = [libvirt_domain.vm]
}

# --- DNS -----------------------------------------------------------------

resource "terraform_data" "bind_zone" {
  count = var.manage_bind_zone ? 1 : 0

  input = {
    zone   = local.network_domain
    script = abspath("${path.module}/scripts/bind-zone.sh")
  }

  provisioner "local-exec" {
    command = "${self.input.script} add ${self.input.zone}"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "${self.input.script} del ${self.input.zone}"
  }
}

resource "dns_a_record_set" "gateway" {
  zone       = "${local.network_domain}."
  name       = var.gateway_dns_name
  addresses  = [local.network_gateway]
  ttl        = 300
  depends_on = [terraform_data.bind_zone]
}

resource "dns_a_record_set" "vms" {
  for_each   = local.vms
  zone       = "${local.network_domain}."
  name       = each.key
  addresses  = each.value.IPaddresses
  ttl        = 300
  depends_on = [terraform_data.bind_zone]
}

resource "dns_a_record_set" "extra" {
  for_each   = var.dns_records
  zone       = "${local.network_domain}."
  name       = each.key
  addresses  = each.value
  ttl        = 300
  depends_on = [terraform_data.bind_zone]
}
