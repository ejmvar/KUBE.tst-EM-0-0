#!?bin/bash

# 5. crear la VM: --import, no --location
virt-install --name lab-k0s --memory 8192 --vcpus 4 \
  --disk /var/lib/libvirt/images/lab-k0s.qcow2,bus=virtio \
  --import --osinfo ubuntu24.04 \
  --cloud-init user-data=./user-data.yaml \
  --network network=default,model=virtio \
  --graphics none --noautoconsole

# 6. IP del guest
virsh domifaddr lab-k0s --source lease

# # To avoid relogin, run:
# sg libvirt -c

# 5. crear la VM: --import, no --location
sg libvirt -c virt-install --name lab-k0s --memory 8192 --vcpus 4 \
  --disk /var/lib/libvirt/images/lab-k0s.qcow2,bus=virtio \
  --import --osinfo ubuntu24.04 \
  --cloud-init user-data=./user-data.yaml \
  --network network=default,model=virtio \
  --graphics none --noautoconsole

# 6. IP del guest
sg libvirt -c virsh domifaddr lab-k0s --source lease
