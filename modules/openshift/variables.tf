variable "project_id" {
  description = "Nazwa klastra (metadata.name) i strefa <project_id>.<domain>."
  type        = string
}

variable "domain" {
  description = "baseDomain klastra."
  type        = string
  default     = "edu.local"
}

variable "network_cidr" {
  description = "machineNetwork. Mastery: .10-.12, workery: .100+, VIP-y: .5 (api) i .6 (ingress)."
  type        = string
}

variable "topology" {
  description = "ha = 3 master + N worker, compact = 3 master (też workery), sno = Single Node OpenShift."
  type        = string
  default     = "ha"
  validation {
    condition     = contains(["ha", "compact", "sno"], var.topology)
    error_message = "topology: ha | compact | sno."
  }
}

variable "workers" {
  description = "Liczba workerów dla topology = ha."
  type        = number
  default     = 3
}

variable "master" {
  description = "Rozmiar masterów; null = domyślne dla topologii (ha 8/16G, compact 12/32G, sno 8/32G)."
  type = object({
    cpu     = optional(number)
    memory  = optional(number)
    disk_gb = optional(number, 120)
  })
  default = {}
}

variable "worker" {
  type = object({
    cpu          = optional(number, 16)
    memory       = optional(number, 32768)
    disk_gb      = optional(number, 120)
    data_disk_gb = optional(number) # dodatkowy dysk (np. pod ODF/LVMS); null = brak
  })
  default = {}
}

variable "api_vip" {
  description = "null = .5 z network_cidr. Nieużywane dla sno."
  type        = string
  default     = null
}

variable "ingress_vip" {
  description = "null = .6 z network_cidr. Nieużywane dla sno."
  type        = string
  default     = null
}

variable "pull_secret" {
  type      = string
  sensitive = true
}

variable "ssh_authorized_keys" {
  type = list(string)
}

variable "openshift_version" {
  description = <<-EOT
    Wersja OpenShift: konkretna ("4.21.4") albo kanał z mirror.openshift.com ("stable-4.20", "latest-4.19", "candidate-4.22").
    Kanał jest rozwiązywany na konkretną wersję w chwili budowania ISO – późniejsze przesunięcie kanału NIE przebudowuje klastra.
    Instalator i oc są pobierane do /var/cache/openshift-install/<wersja>.
  EOT
  type        = string
  default     = "stable-4.21"
  validation {
    condition     = can(regex("^((stable|fast|latest|candidate)-)?4\\.[0-9]+(\\.[0-9]+)?$", var.openshift_version))
    error_message = "openshift_version: np. 4.21.4, stable-4.20, latest-4.19."
  }
}

variable "openshift_mirror" {
  type    = string
  default = "https://mirror.openshift.com/pub/openshift-v4/x86_64/clients/ocp"
}

variable "openshift_install" {
  description = "Własna binarka openshift-install (nadpisuje openshift_version). null = pobierz wg openshift_version."
  type        = string
  default     = null
}

variable "extra_manifests_dir" {
  description = "Katalog z dodatkowymi manifestami wkładanymi do ISO (katalog openshift/ instalatora). null = brak."
  type        = string
  default     = null
}

variable "iso_dir" {
  description = "Katalog na ISO (musi być czytelny dla qemu)."
  type        = string
  default     = "/var/lib/libvirt/iso"
}

variable "interface_name" {
  description = "Nazwa NIC w RHCOS (virtio na maszynie pc -> ens3). Mapowana po MAC."
  type        = string
  default     = "ens3"
}

variable "cluster_network" {
  type    = string
  default = "10.128.0.0/14"
}

variable "service_network" {
  type    = string
  default = "172.30.0.0/16"
}
