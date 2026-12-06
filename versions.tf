terraform {
  required_version = ">= 1.9" # moved z null_resource do terraform_data

  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.8.3" # 0.9 to przepisany provider z innym schematem
    }
    dns = {
      source  = "hashicorp/dns"
      version = "~> 3.4"
    }
  }
}
