# --- projekt / sieć ---------------------------------------------------------

variable "project_id" {
  description = "Krótka nazwa środowiska (c1d, oc1d...). Trafia do nazw zasobów i do strefy DNS <project_id>.<domain>."
  type        = string
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,10}$", var.project_id))
    error_message = "project_id: małe litery/cyfry/myślnik, max 11 znaków (bridge 'tf--<id>' ma limit 15 znaków)."
  }
}

variable "domain" {
  type    = string
  default = "edu.local"
}

variable "network_cidr" {
  type = string
  validation {
    condition     = can(cidrhost(var.network_cidr, 1))
    error_message = "network_cidr musi być poprawnym CIDR, np. 10.21.1.0/24."
  }
}

variable "network_gateway" {
  description = "Domyślnie pierwszy adres z network_cidr."
  type        = string
  default     = null
}

variable "dns_forwarder" {
  description = "Serwer DNS, do którego dnsmasq sieci libvirt przekazuje zapytania (BIND na hoście)."
  type        = string
  default     = "192.168.1.58"
}

variable "network_dns_hosts" {
  description = "Statyczne wpisy w dnsmasq sieci libvirt (nazwa => IP), np. gdy forwarder to nie lokalny BIND."
  type        = map(string)
  default     = {}
}

variable "gateway_dns_name" {
  description = "Nazwa rekordu A wskazującego na bramę (host KVM) w strefie projektu."
  type        = string
  default     = "xeon"
}

variable "dns_records" {
  description = "Dodatkowe rekordy A w strefie projektu, np. { \"api\" = [\"10.21.1.5\"], \"*.apps\" = [...] }."
  type        = map(list(string))
  default     = {}
}

variable "manage_bind_zone" {
  description = "Czy zakładać/usuwać strefę <project_id>.<domain> w lokalnym BIND (scripts/bind-zone.sh)."
  type        = bool
  default     = true
}

# --- obrazy / dyski -------------------------------------------------------

variable "base_image" {
  description = "Domyślny obraz qcow2 z templates_dir dla VM, które nie mają własnego base_image. null = pusty dysk."
  type        = string
  default     = null
}

variable "templates_dir" {
  type    = string
  default = "/var/lib/libvirt/templates"
}

variable "images_dir" {
  type    = string
  default = "/var/lib/libvirt/images"
}

variable "empty_boot_disk_size_gb" {
  description = "Rozmiar pustego dysku systemowego (VM bez base_image, np. węzły OpenShift), gdy VM nie ma disk_gb."
  type        = number
  default     = 120
}

variable "disk_suffix" {
  description = "Rozszerzenie plików dysków. 'gcow2' to historyczna literówka – zmiana na istniejącym środowisku ODTWORZY dyski (utrata danych)."
  type        = string
  default     = "gcow2"
}

# --- VM -------------------------------------------------------------------

variable "vms" {
  description = "Mapa VM: klucz = krótka nazwa hosta."
  type = map(object({
    cpu         = number
    memory      = number # MiB
    IPaddresses = list(string)

    mac        = optional(string) # domyślnie wyliczany z IP
    base_image = optional(string) # nadpisuje var.base_image
    disk_gb    = optional(number) # z obrazem: nakładka qcow2 o tym rozmiarze; null = pełna kopia obrazu (zgodność z 1.x)
    iso        = optional(string) # ścieżka do ISO podpiętego jako CD-ROM; boot: dysk, potem CD-ROM
    cloud_init = optional(bool, true)

    additional_disk = optional(object({
      name    = optional(string, "data")
      size_gb = number
    }))

    # dokładane do cloud-config VM
    packages = optional(list(string), [])
    runcmd   = optional(list(string), [])
    write_files = optional(list(object({
      path        = string
      content     = string
      permissions = optional(string, "0644")
    })), [])
  }))

  validation {
    condition     = alltrue([for k, v in var.vms : length(v.IPaddresses) > 0])
    error_message = "Każda VM musi mieć przynajmniej jeden adres w IPaddresses."
  }
}

variable "cpu_model" {
  description = "Model CPU wymuszany przez XSLT (host-passthrough nie działa poprawnie na tym hoście). null = domyślny z libvirt."
  type        = string
  default     = "Broadwell-noTSX-IBRS"
}

# --- dostęp / subskrypcja --------------------------------------------------

variable "root_password_hash" {
  description = "Hash SHA-512 hasła roota (mkpasswd -m sha-512). null = hasło zablokowane, tylko klucz SSH."
  type        = string
  default     = null
}

variable "ssh_authorized_keys" {
  type    = list(string)
  default = []
}

variable "rh_subscription" {
  description = "Rejestracja RHEL przez cloud-init (moduł rh_subscription). null = bez rejestracji. Przy destroy VM jest wyrejestrowywana przez ssh."
  type = object({
    username = string
    password = string
  })
  default = null
}
