

m=$(cat<<LLLL
 user-data.yaml:

 ```yaml
   #cloud-config
   hostname: lab-k0s
   users:
     - name: qq
       sudo: ALL=(ALL) NOPASSWD:ALL      # el preflight de k0s exige sudo -n
       shell: /bin/bash
       ssh_authorized_keys:
         - PEGA_AQUI_TU_CLAVE_PUBLICA
   package_update: true
   packages: [curl, tar, git, ca-certificates, podman, uidmap]
   resize_rootfs: true
 ```
LLLL
)
