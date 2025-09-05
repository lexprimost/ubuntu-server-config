#!/bin/bash
set -Eeuo pipefail

function getCurrentDir() {
    local current_dir="${BASH_SOURCE[0]%/*}"
    if [[ ! -d "${current_dir}" ]]; then current_dir="$PWD"; fi
    echo "${current_dir}"
}

function includeDependencies() {
    # shellcheck source=./setupLibrary.sh
    source "${current_dir}/setupLibrary.sh"
}

current_dir=$(getCurrentDir)
includeDependencies
output_file="output.log"

function main() {
    # Initialiser les variables pour éviter "unbound variable"
    local sshKey=""
    local sshPasswordAuth=""
    local permitRoot=""

    read -rp "Do you want to create a new non-root user? (Recommended) [Y/N] " createUser

    # Run setup functions
    trap cleanup EXIT SIGHUP SIGINT SIGTERM

    if [[ $createUser == [nN] ]]; then
        username=$(whoami)
        updateUserAccount "${username}"
    elif [[ $createUser == [yY] ]]; then
        read -rp "Enter the username of the new user account: " username
        addUserAccount "${username}"
    else
        echo 'This is not a valid choice!'
        exit 1
    fi

    # 1) Choix: autoriser le login SSH par mot de passe ?
    read -rp "Do you want to allow SSH password login? [Y/N] " allowPassword
    if [[ $allowPassword == [yY] ]]; then
        sshPasswordAuth="yes"
        echo "You can optionally paste a public SSH key for ${username} (leave empty to skip)."
        read -rp $'Paste the public SSH key (or press Enter to skip):\n' sshKey || true
    elif [[ $allowPassword == [nN] ]]; then
        sshPasswordAuth="no"
        read -rp $'Password login will be disabled.\nPaste the public SSH key for the new user (REQUIRED):\n' sshKey
        if [[ -z "${sshKey// }" ]]; then
            echo "Public key is required when password login is disabled. Aborting."
            exit 1
        fi
    else
        echo 'This is not a valid choice!'
        exit 1
    fi

    # 2) Choix: autoriser le login root ?
    read -rp "Do you want to allow SSH root login? [Y/N] (default N) " allowRoot
    allowRoot="${allowRoot:-N}"   # valeur par défaut = N

    if [[ $allowRoot == [yY] ]]; then
        permitRoot="prohibit-password"
        echo "Root login will be allowed with KEY ONLY (PermitRootLogin prohibit-password)."
    else
        permitRoot="no"
        echo "Root login will be disabled (PermitRootLogin no)."
    fi

    echo 'Running setup script...'
    logTimestamp "${output_file}"

    # Rediriger logs vers fichier, garder FD3 pour messages console
    exec 3>&1 >>"${output_file}" 2>&1

    disableSudoPassword "${username}"

    # Ajouter la clé publique si fournie (obligatoire si password=no)
    if [[ -n "${sshKey}" ]]; then
        addSSHKey "${username}" "${sshKey}"
    fi

    # Appliquer config SSH selon choix
    changeSSHConfig "${sshPasswordAuth}" "${permitRoot}"

    setupUfw

    if ! hasSwap; then
        setupSwap
    fi

    setupTimezone

    echo "Configuring System Time... " >&3
    configureNTP

    # Redémarrage SSH compatible Ubuntu/Debian
    if command -v systemctl >/dev/null 2>&1; then
        sudo systemctl restart ssh || sudo systemctl restart sshd || true
    else
        sudo service ssh restart || sudo service sshd restart || true
    fi

    cleanup

    echo "Setup Done! Log file is located at ${output_file}" >&3
}

function setupSwap() {
    createSwap
    mountSwap
    tweakSwapSettings "10" "50"
    saveSwapSettings "10" "50"
}

function hasSwap() {
    # Plus robuste que le test sur /swapfile uniquement
    sudo swapon --noheadings | grep -q .
}

function cleanup() {
    if [[ -f "/etc/sudoers.bak" ]]; then
        revertSudoers
    fi
}

function logTimestamp() {
    local filename=${1}
    {
        echo "==================="
        echo "Log generated on $(date)"
        echo "==================="
    } >>"${filename}" 2>&1
}

function setupTimezone() {
    echo -ne "Enter the timezone for the server (Default is 'Africa/Dakar'):\n" >&3
    read -r timezone
    if [ -z "${timezone}" ]; then
        timezone="Africa/Dakar"
    fi
    setTimezone "${timezone}"
    echo "Timezone is set to $(cat /etc/timezone)" >&3
}

main
