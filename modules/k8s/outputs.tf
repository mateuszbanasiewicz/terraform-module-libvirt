output "vms" {
  value = module.vms.vms
}

output "api" {
  value = "https://api.${local.zone}:6443"
}

output "kubeconfig" {
  value      = local.kubeconfig
  depends_on = [terraform_data.cluster]
}

output "gateway" {
  description = "Wspólny Gateway (gateway/apps) dla *.apps – HTTPRoute podpinają się przez parentRefs."
  value = {
    ip       = local.gateway_ip
    hostname = "*.apps.${local.zone}"
    lb_pool  = local.lb_pool
  }
}

output "versions" {
  value = {
    kubernetes  = var.kubernetes_version
    crio        = local.crio_full
    cilium      = var.cilium_version
    gateway_api = var.gateway_api_version
  }
}
