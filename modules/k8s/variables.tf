# --- projekt / sieć (przekazywane do modułu bazowego) ------------------------

variable "project_id" {
  type = string
}

variable "domain" {
  type    = string
  default = "edu.local"
}

variable "network_cidr" {
  description = "Sieć projektu. Master dostaje .10, workery .11, .12, ..."
  type        = string
}

variable "base_image" {
  type    = string
  default = "rhel-9.6-x86_64-kvm.qcow2"
}

variable "ssh_authorized_keys" {
  type    = list(string)
  default = []
}

variable "rh_subscription" {
  description = "Wymagane dla RHEL: bez rejestracji dnf nie zainstaluje iptables/conntrack."
  type = object({
    username = string
    password = string
  })
  default = null
}

variable "root_password_hash" {
  type    = string
  default = null
}

# --- topologia: 1 master + N workerów ---------------------------------------

variable "master" {
  type = object({
    cpu     = optional(number, 4)
    memory  = optional(number, 8192)
    disk_gb = optional(number, 50)
  })
  default = {}
}

variable "workers" {
  description = "Liczba workerów (0 = master przyjmuje pody)."
  type        = number
  default     = 2
}

variable "worker" {
  type = object({
    cpu     = optional(number, 4)
    memory  = optional(number, 8192)
    disk_gb = optional(number, 50)
  })
  default = {}
}

# --- wersje -----------------------------------------------------------------

variable "kubernetes_version" {
  description = "\"1.36\" = najnowszy patch z pkgs.k8s.io, \"1.36.7\" = dokładnie ta wersja. Cilium 1.20 wspiera 1.33-1.36."
  type        = string
  default     = "1.36"
  validation {
    condition     = can(regex("^1\\.[0-9]+(\\.[0-9]+)?$", var.kubernetes_version))
    error_message = "kubernetes_version: np. 1.35 albo 1.35.4."
  }
}

variable "crio_version" {
  description = "CRI-O: \"1.36\" albo \"1.36.10\"; null = ta sama wersja minor co Kubernetes (najnowszy patch)."
  type        = string
  default     = null
}

variable "cilium_version" {
  type    = string
  default = "1.20.5"
}

variable "cilium_cli_version" {
  type    = string
  default = "v0.20.3"
}

variable "gateway_api_version" {
  description = "Wersja CRD Gateway API wymagana przez Cilium 1.20."
  type        = string
  default     = "v1.6.1"
}

# --- sieci klastra ----------------------------------------------------------

variable "pod_cidr" {
  type    = string
  default = "10.244.0.0/16"
}

variable "service_cidr" {
  type    = string
  default = "10.96.0.0/12"
}

variable "lb_pool" {
  description = "Pula adresów LoadBalancer (Cilium LB-IPAM + L2 announcements). null = ostatnia /27 sieci projektu."
  type        = string
  default     = null
}

variable "kubeconfig_path" {
  description = "Gdzie zapisać kubeconfig admina. null = <katalog projektu>/kubeconfig."
  type        = string
  default     = null
}
