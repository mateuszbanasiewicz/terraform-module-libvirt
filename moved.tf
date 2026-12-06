# Zmiany nazw zasobów względem 1.x – Terraform przeniesie stan zamiast niszczyć VM.
moved {
  from = libvirt_domain.domain_master
  to   = libvirt_domain.vm
}
moved {
  from = libvirt_volume.volume
  to   = libvirt_volume.boot
}
moved {
  from = libvirt_volume.additional_volume
  to   = libvirt_volume.additional
}
moved {
  from = libvirt_cloudinit_disk.cloudinit_disk
  to   = libvirt_cloudinit_disk.seed
}
moved {
  from = null_resource.bind
  to   = terraform_data.bind_zone[0]
}
moved {
  from = dns_a_record_set.dns_records
  to   = dns_a_record_set.extra
}
