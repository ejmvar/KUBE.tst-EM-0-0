#!/bin/bash
#
# preferred (avoids VirtualBox vms)

sudo apt install -y qemu-system-x86 libvirt-daemon-system virtinst libosinfo-bin
sudo usermod -aG libvirt,kvm "$USER" # reloguearte después
virt-install --name lab-k0s --memory 8192 --vcpus 4 --disk size=40 \
  --location https://cloud-images.ubuntu.com/releases/24.04/release/ubuntu-24.04-server-cloudimg-amd64.img \
  --osinfo ubuntu24.04 --cloud-init user-data=user-data.yaml

m=$(cat<<LLLL

ERROR    Error validating install location: Could not find an installable distribution at URL 'https://cloud-images.ubuntu.com/releases/24.04/release/ubuntu-24.04-server-cloudimg-amd64.img'

The location must be the root directory of an install tree.
See virt-install man page for various distro examples.

LLLL
)

# Pointed to:
# Downloaded to /W/ISOS.Kiosk/
# File: /W/ISOS.Kiosk/ubuntu-24.04-server-cloudimg-amd64.img


