#!/bin/bash

virt-install --osinfo list | grep ubuntu

m=$(
  cat <<LLLL

❯ virt-install --osinfo list | grep ubuntu | grep 24
ubuntu24.10, ubuntuoracular
ubuntu-lts-latest, ubuntu24.04, ubuntunoble


# if valid not to require a specific match:
# Add this to your command:
--osinfo detect=on,require=off

LLLL
)
