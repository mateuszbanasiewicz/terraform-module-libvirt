output "network" {
  value = {
    name    = libvirt_network.network.name
    cidr    = var.network_cidr
    gateway = local.network_gateway
    prefix  = local.prefix_length
    domain  = local.network_domain
  }
}

output "vms" {
  value = {
    for k, v in local.vms : k => {
      fqdn           = v.fqdn
      ip             = v.ip
      mac            = v.mac
      libvirt_domain = libvirt_domain.vm[k].name
    }
  }
}

# Po tym output wrappery czekają na DNS (rekordy muszą istnieć przed instalacją klastra)
output "dns_ready" {
  value = length(dns_a_record_set.extra) + length(dns_a_record_set.vms) + length(dns_a_record_set.gateway.addresses)
}
