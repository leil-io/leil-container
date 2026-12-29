#! /bin/bash

set -e # Exit on error

TARGET_CONF_DIR="/etc/leil"
DEFAULT_CONF_SRC_DIR="/usr/share/doc/saunafs-metalogger/examples"
TARGET_DATA_DIR="/var/lib/leil"
SAUNAFS_USER="saunafs"

# Gives a directory tree to the saunafs user, unless all of it is theirs
# already: a recursive chown on every start rewrites the owner of each file
# for nothing.
function chown_if_needed() {
	local dir="${1}" foreign
	# Assigned on its own, so that a failing find stops the start instead of
	# passing for a tree with nothing to change
	foreign="$(find "${dir}" \( ! -user "${SAUNAFS_USER}" -o ! -group "${SAUNAFS_USER}" \) -print -quit)"
	if [ -n "${foreign}" ]; then
		chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${dir}"
	fi
}

# LEIL_UID and LEIL_GID give the saunafs user of the image another uid and
# gid, usually those of the saunafs user of the host. The service then runs
# under them, and the mounted directories keep the owner they have on the
# host. Without them the uid is whatever was free when the image was built.
LEIL_UID="${LEIL_UID:-}"
LEIL_GID="${LEIL_GID:-}"

function use_given_ids() {
	local id
	for id in "${LEIL_UID}" "${LEIL_GID}"; do
		if [ -n "${id}" ] && { [[ ! "${id}" =~ ^[0-9]+$ ]] || [ "${id}" -eq 0 ]; }; then
			echo "ERROR: LEIL_UID and LEIL_GID must be numbers above 0, got '${id}'."
			exit 1
		fi
	done
	# Written to passwd and group directly: usermod would walk the home
	# directory of the user, which is the data directory, to hand over its
	# files
	if [ -n "${LEIL_GID}" ]; then
		sed -i -E "s/^(${SAUNAFS_USER}:[^:]*:)[0-9]+:/\\1${LEIL_GID}:/" /etc/group
		sed -i -E "s/^(${SAUNAFS_USER}:[^:]*:[0-9]+:)[0-9]+:/\\1${LEIL_GID}:/" /etc/passwd
	fi
	if [ -n "${LEIL_UID}" ]; then
		sed -i -E "s/^(${SAUNAFS_USER}:[^:]*:)[0-9]+:/\\1${LEIL_UID}:/" /etc/passwd
	fi
}

use_given_ids

# Master address, e.g. the uRaft floating IP of an HA cluster. When set,
# it replaces the address in the configuration on every start.
MASTER_HOST="${MASTER_HOST:-}"

echo "Ensuring LeilFS Metalogger directories and configurations..."

mkdir -p "${TARGET_CONF_DIR}"

# Check if main config file exists, if not, copy the default
if [ ! -f "${TARGET_CONF_DIR}/leil-metalogger.cfg" ]; then
	echo "'${TARGET_CONF_DIR}/leil-metalogger.cfg' not found. Copying default configuration from '${DEFAULT_CONF_SRC_DIR}'..."
	if [ -f "${DEFAULT_CONF_SRC_DIR}/leil-metalogger.cfg" ]; then
		cp -v "${DEFAULT_CONF_SRC_DIR}/leil-metalogger.cfg" "${TARGET_CONF_DIR}/leil-metalogger.cfg"
		echo "Default leil-metalogger.cfg copied."
	else
		echo "ERROR: Default configuration source file '${DEFAULT_CONF_SRC_DIR}/leil-metalogger.cfg' does not exist."
		exit 1
	fi
else
	echo "Existing '${TARGET_CONF_DIR}/leil-metalogger.cfg' found."
fi

# Ensure MASTER_HOST points to the master. Without an override, a fresh
# configuration uses 'master', the hostname of the service container
# running the master, and an existing one is left as it is.
if [ -n "${MASTER_HOST}" ]; then
    echo "Setting MASTER_HOST to '${MASTER_HOST}' in leil-metalogger.cfg"
    sed -i '/^[[:space:]]*MASTER_HOST[[:space:]]*=/d' "${TARGET_CONF_DIR}/leil-metalogger.cfg"
    echo "MASTER_HOST = ${MASTER_HOST}" >> "${TARGET_CONF_DIR}/leil-metalogger.cfg"
elif ! grep -q '^[[:space:]]*MASTER_HOST[[:space:]]*=' "${TARGET_CONF_DIR}/leil-metalogger.cfg" \
    && grep -q '^# *MASTER_HOST *= *sfsmaster' "${TARGET_CONF_DIR}/leil-metalogger.cfg"; then
    echo "Setting MASTER_HOST to 'master' in leil-metalogger.cfg"
    sed -i 's/^# *MASTER_HOST *= *sfsmaster/MASTER_HOST = master/' "${TARGET_CONF_DIR}/leil-metalogger.cfg"
fi

mkdir -p "${TARGET_DATA_DIR}"

# Set ownership
echo "Setting final ownership for '${TARGET_CONF_DIR}' and '${TARGET_DATA_DIR}' to '${SAUNAFS_USER}'..."
chown_if_needed "${TARGET_CONF_DIR}"
chown_if_needed "${TARGET_DATA_DIR}"

echo "Starting LeilFS Metalogger..."
# Replace shell with leil-metalogger process
exec leil-metalogger -d -u
