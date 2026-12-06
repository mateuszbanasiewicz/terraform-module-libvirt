# terraform-module-libvirt 2.0

Moduły Terraform do budowania środowisk labowych na KVM/libvirt. Bez Ansible: Terraform + cloud-init.

| Moduł | Co tworzy |
|---|---|
| `.` (główny) | sieć libvirt, pula, VM (RHEL z cloud-init albo puste dyski + ISO), strefa i rekordy w BIND |
| `modules/k8s` | Kubernetes (kubeadm, CRI-O) + Cilium (bez kube-proxy) + Gateway API, 1 master + N workerów |
| `modules/openshift` | OpenShift agent-based z ISO: `ha` (3+N), `compact` (3), `sno` (1) |

Przykłady: `examples/rhel`, `examples/k8s`, `examples/openshift` (+ `examples/providers.tf.example`).

## Wymagania hosta

- libvirt/qemu-kvm, obrazy qcow2 RHEL w `/var/lib/libvirt/templates`
- BIND z kluczem TSIG `tsig-key` i plikiem stref `/etc/named/configs/named.edu.local.zones`
  (strefy projektów zakłada/usuwa `scripts/bind-zone.sh`, rekordy – provider `dns`)
- `ssh` do VM kluczem roota (oczekiwanie na klaster, wyrejestrowanie RHEL przy destroy)
- OpenShift: dostęp do mirror.openshift.com (instalator pobierany do `/var/cache/openshift-install/<wersja>`)

## Moduł główny

- `vms` – mapa VM: `cpu`, `memory`, `IPaddresses`; opcjonalnie `base_image`, `disk_gb` (nakładka qcow2
  o tym rozmiarze; bez niego pełna kopia obrazu jak w 1.x), `iso`, `additional_disk`, `packages`, `runcmd`, `write_files`.
- `rh_subscription` – rejestracja RHEL przez cloud-init; przy destroy `subscription-manager unregister`.
- MAC wyliczany z IP (`10.21.1.10` → `52:54:0A:15:01:0A`), statyczne IP przez cloud-init.
- cloud-init działa tylko przy pierwszym starcie; zmiana szablonu nie rusza istniejących VM.
- Terraform nie włącza ani nie wyłącza VM (`running` ignorowane). Uwaga: provider 0.8.3 startuje domenę
  przy każdej aktualizacji jej definicji w miejscu.

## Wersje

- Kubernetes: `kubernetes_version = "1.36"` (najnowszy patch) albo `"1.35.10"` (dokładnie). Cilium 1.20 wspiera 1.33–1.36.
- OpenShift: `openshift_version = "4.21.4"` albo kanał `"stable-4.20"`, `"latest-4.19"`, `"candidate-4.22"`.
  Kanał jest rozwiązywany przy budowie ISO – późniejsze przesunięcie kanału nie przebudowuje klastra.

## Migracja z 1.x

`moved.tf` przenosi zasoby 1.x (`domain_master` → `vm`, `volume` → `boot`, `cloudinit_disk` → `seed`,
`null_resource.bind` → `terraform_data.bind_zone`). Różnice providera 0.7.x (typ domeny, konsola, grafika,
ścieżka puli) są ignorowane, żeby nie odtwarzać VM. Dla środowisk z 1.0.x ustaw `cpu_model = null`,
a jeśli sieć miała forwarder `8.8.8.8` – `dns_forwarder = "8.8.8.8"` (+ `network_dns_hosts`).
Przed `apply` zawsze sprawdź `terraform plan`: nie może być `must be replaced` dla puli, dysków ani VM.

Moduł źródłowy wskazuj ścieżką względną (`../../terraform-module-libvirt`) albo z gita –
ścieżka absolutna jest kopiowana do `.terraform/modules` i psuje odwołania `../..` w podmodułach.
