#!/bin/bash

m=$(
  cat <<LLLL


sg libvirt -c virt-install --name lab-k0s --memory 8192 --vcpus 4 \
  --disk /var/lib/libvirt/images/lab-k0s.qcow2,bus=virtio \
  --import --osinfo ubuntu24.04 \
  --cloud-init user-data=./user-data.yaml \
  --network network=default,model=virtio \
  --graphics none --noautoconsole

---
virt-install --osinfo list | grep ubuntu

---

sg libvirt -c virt-install --name lab-k0s --memory 8192 --vcpus 4 \
  --disk /var/lib/libvirt/images/lab-k0s.qcow2,bus=virtio \
  --import --osinfo ubuntu24.04 \
  --cloud-init user-data=./user-data.yaml \
  --network network=default,model=virtio \
  --graphics none --noautoconsole  \
  --osinfo detect=on,require=off










LLLL
)
