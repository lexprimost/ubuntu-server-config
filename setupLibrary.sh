#!/bin/bash

# Update the user account
# Arguments:
#   Account Username
function updateUserAccount() {
    local username=${1}
    sudo passwd -d "${username}"
    sudo usermod -aG sudo "${username}"
}

# Add the new user account
# Arguments:
#   Account Username
#   Flag to determine if user account is added silently. (With / Without GECOS prompt)
function addUserAccount() {
    local username=${1}
    local silent_mode=${2}

    if [[ ${silent_mode} == "true" ]]; then
        sudo adduser --disabled-password --gecos '' "${username}"
    else
        sudo adduser --disabled-password "${username}"
    fi

    sudo usermod -aG sudo "${username}"
    sudo passwd -d "${username}"
}

# Add the local machine public SSH Key for the new user account
# Arguments:
#   Account Username
#   Public SSH Key (single line, starting with ssh-ed25519/ssh-rsa)
function addSSHKey() {
    local username=${1}
    local sshKey=${2}

    # Prépare le dossier .ssh avec permissions strictes
    execAsUser "${username}" "mkdir -p ~/.ssh && chmod 700 ~/.ssh"

    # Écrit la clé telle quelle, sans guillemets parasites, + newline
    execAsUser "${username}" "printf '%s\n' '${sshKey}' >> ~/.ssh/authorized_keys"

    # Permissions strictes sur le fichier
    execAsUser "${username}" "chmod 600 ~/.ssh/authorized_keys"
}

# Execute a command as a certain user
# Arguments:
#   Account Username
#   Command to be executed
function execAsUser() {
    local username=${1}
    local exec_command=${2}
    sudo -u "${username}" -H bash -c "${exec_command}"
}

# Modify the sshd_config file
# Arguments:
#   $1 = PasswordAuthentication (yes|no)
#   $2 = PermitRootLogin (no|prohibit-password|yes)
function changeSSHConfig() {
    local pw_auth=${1}
    local permit_root=${2}

    # ---- PasswordAuthentication yes|no ----
    if grep -qE '^\s*PasswordAuthentication' /etc/ssh/sshd_config; then
        sudo sed -re "s/^\s*(PasswordAuthentication)\s+.*/PasswordAuthentication ${pw_auth}/" -i /etc/ssh/sshd_config
    else
        echo "PasswordAuthentication ${pw_auth}" | sudo tee -a /etc/ssh/sshd_config >/dev/null
    fi

    # ---- PubkeyAuthentication yes (toujours) ----
    if grep -qE '^\s*PubkeyAuthentication' /etc/ssh/sshd_config; then
        sudo sed -re 's/^\s*(PubkeyAuthentication)\s+.*/PubkeyAuthentication yes/' -i /etc/ssh/sshd_config
    else
        echo "PubkeyAuthentication yes" | sudo tee -a /etc/ssh/sshd_config >/dev/null
    fi

    # ---- AuthorizedKeysFile standard si absent ----
    if ! grep -qE '^\s*AuthorizedKeysFile' /etc/ssh/sshd_config; then
        echo "AuthorizedKeysFile .ssh/authorized_keys" | sudo tee -a /etc/ssh/sshd_config >/dev/null
    fi

    # ---- PermitRootLogin no|prohibit-password|yes ----
    if grep -qE '^\s*PermitRootLogin' /etc/ssh/sshd_config; then
        sudo sed -re "s/^\s*(PermitRootLogin)\s+.*/PermitRootLogin ${permit_root}/" -i /etc/ssh/sshd_config
    else
        echo "PermitRootLogin ${permit_root}" | sudo tee -a /etc/ssh/sshd_config >/dev/null
    fi
}

# Setup the Uncomplicated Firewall
function setupUfw() {
    sudo apt-get update -y
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ufw
    sudo ufw allow OpenSSH
    yes y | sudo ufw enable
}

# Create the swap file based on amount of physical memory on machine (Maximum size of swap is 4GB)
function createSwap() {
   local swapmem=$(($(getPhysicalMemory) * 2))

   # Anything over 4GB in swap is probably unnecessary as a RAM fallback
   if [ ${swapmem} -gt 4 ]; then
        swapmem=4
   fi

   sudo fallocate -l "${swapmem}G" /swapfile
   sudo chmod 600 /swapfile
   sudo mkswap /swapfile
   sudo swapon /swapfile
}

# Mount the swapfile
function mountSwap() {
    sudo cp /etc/fstab /etc/fstab.bak
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
}

# Modify the swapfile settings
# Arguments:
#   new vm.swappiness value
#   new vm.vfs_cache_pressure value
function tweakSwapSettings() {
    local swappiness=${1}
    local vfs_cache_pressure=${2}

    sudo sysctl vm.swappiness="${swappiness}"
    sudo sysctl vm.vfs_cache_pressure="${vfs_cache_pressure}"
}

# Save the modified swap settings
# Arguments:
#   new vm.swappiness value
#   new vm.vfs_cache_pressure value
function saveSwapSettings() {
    local swappiness=${1}
    local vfs_cache_pressure=${2}

    echo "vm.swappiness=${swappiness}" | sudo tee -a /etc/sysctl.conf
    echo "vm.vfs_cache_pressure=${vfs_cache_pressure}" | sudo tee -a /etc/sysctl.conf
}

# Set the machine's timezone
# Arguments:
#   tz data timezone
function setTimezone() {
    local timezone=${1}
    echo "${timezone}" | sudo tee /etc/timezone >/dev/null
    sudo ln -fs "/usr/share/zoneinfo/${timezone}" /etc/localtime
    sudo dpkg-reconfigure -f noninteractive tzdata
}

# Configure Network Time Protocol
function configureNTP() {
    ubuntu_version="$(lsb_release -sr 2>/dev/null || echo '20.04')"

    if command -v systemctl >/dev/null && [[ $(awk 'BEGIN{print ("'$ubuntu_version'" >= 20.04)?1:0}') -eq 1 ]]; then
        sudo systemctl restart systemd-timesyncd
    else
        sudo apt-get update -y
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ntp
        # force NTP to sync
        sudo service ntp stop
        sudo ntpd -gq || true
        sudo service ntp start
    fi
}

# Gets the amount of physical memory in GB (rounded up) installed on the machine
function getPhysicalMemory() {
    local phymem
    phymem="$(free -g | awk '/^Mem:/{print $2}')"
    if [[ -z "${phymem}" || ${phymem} == '0' ]]; then
        echo 1
    else
        echo "${phymem}"
    fi
}

# Disables the sudo password prompt for a user account by editing /etc/sudoers
# Arguments:
#   Account username
function disableSudoPassword() {
    local username="${1}"
    sudo cp /etc/sudoers /etc/sudoers.bak
    sudo bash -c "echo '${username} ALL=(ALL) NOPASSWD: ALL' | (EDITOR='tee -a' visudo)"
}

# Reverts the original /etc/sudoers file before this script is ran
function revertSudoers() {
    sudo cp /etc/sudoers.bak /etc/sudoers
    sudo rm -rf /etc/sudoers.bak
}