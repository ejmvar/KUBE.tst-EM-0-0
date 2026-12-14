#!/bin/bash
#
#
# Copiar al pool no es capricho: /var/lib/libvirt/images es el único camino que qemu puede escribir y el que AppArmor permite por
# defecto. Usar /W/... directamente es pedir un fallo de permisos.
#
sudo cp /W/ISOS.Kiosk/ubuntu-24.04-server-cloudimg-amd64.img \
  /var/lib/libvirt/images/lab-k0s.qcow2
sudo qemu-img resize /var/lib/libvirt/images/lab-k0s.qcow2 40G

sudo ls -la /var/lib/libvirt/images/
