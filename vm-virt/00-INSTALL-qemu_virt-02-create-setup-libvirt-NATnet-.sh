#!/bin/bash
#
#
#
# 1. levantar libvirt y crear la red NAT (falta en este host)
sudo systemctl start libvirtd
sudo virsh net-define /usr/share/libvirt/networks/default.xml
sudo virsh net-start default
sudo virsh net-autostart default

# 2. cerrar sesión y volver a entrar (para el grupo libvirt)
#    sin esto, virsh sigue dando Permission denied

# 3. disco: copiar al pool y agrandar a 40 GiB
sudo cp /W/ISOS.Kiosk/ubuntu-24.04-server-cloudimg-amd64.img \
  /var/lib/libvirt/images/lab-k0s.qcow2
sudo qemu-img resize /var/lib/libvirt/images/lab-k0s.qcow2 40G

# Copiar al pool no es capricho: /var/lib/libvirt/images es el único camino que qemu puede escribir y el que AppArmor permite por
# defecto. Usar /W/... directamente es pedir un fallo de permisos.
#
# ```bash
#   # 4. clave SSH si no tenés
#   ssh-keygen -t ed25519 -C lab-k0s
# ```
m=$(
  cat <<LLLL

❯ ssh-keygen -t ed25519 -C lab-k0s -f ~/.ssh/id_ed25519_lab_k0s

Your identification has been saved in /home/qq/.ssh/id_ed25519_lab_k0s
Your public key has been saved in /home/qq/.ssh/id_ed25519_lab_k0s.pub
The key fingerprint is:
SHA256:JIjhhhTFlSWh/KzdQW2wQM/YlnCffJCBlnRHWLeV3Ag lab-k0s

LLLL
)
