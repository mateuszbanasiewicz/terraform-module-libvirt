output "vms" {
  value = module.vms.vms
}

output "topology" {
  value = var.topology
}

output "api" {
  value = "https://api.${local.zone}:6443"
}

output "console" {
  value = "https://console-openshift-console.apps.${local.zone}"
}

output "kubeconfig" {
  value      = "${local.work_dir}/install/auth/kubeconfig"
  depends_on = [terraform_data.install]
}

output "kubeadmin_password_file" {
  value      = "${local.work_dir}/install/auth/kubeadmin-password"
  depends_on = [terraform_data.install]
}

output "vips" {
  value = local.sno ? null : { api = local.api_vip, ingress = local.ingress_vip }
}

output "openshift_version" {
  description = "Zainstalowana wersja (z openshift-install version)."
  value       = try(regex("openshift-install (\\S+)", file("${local.work_dir}/version.txt"))[0], var.openshift_version)
  depends_on  = [terraform_data.iso]
}

output "oc" {
  description = "Klient oc w wersji klastra (pusty, gdy użyto własnego openshift_install)."
  value       = "${local.work_dir}/bin/oc"
}
