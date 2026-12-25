#! /bin/bash

set -e # Exit immediately if a command exits with a non-zero status.

TARGET_CONF_DIR="/etc/leil"
DEFAULT_CONF_SRC_DIR="/usr/share/doc/saunafs-chunkserver/examples"
TARGET_DATA_DIR="/var/lib/leil" # For chunkserver's own operational data/logs, if any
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

CONFIGURED_HDD_PATHS=()

echo "Ensuring LeilFS Chunkserver directories and configurations..."

mkdir -p "${TARGET_CONF_DIR}"

# Copy default leil-chunkserver.cfg if not present
if [ ! -f "${TARGET_CONF_DIR}/leil-chunkserver.cfg" ]; then
	echo "'${TARGET_CONF_DIR}/leil-chunkserver.cfg' not found. Copying default from '${DEFAULT_CONF_SRC_DIR}'..."
	if [ -f "${DEFAULT_CONF_SRC_DIR}/leil-chunkserver.cfg" ]; then
		cp -v "${DEFAULT_CONF_SRC_DIR}/leil-chunkserver.cfg" "${TARGET_CONF_DIR}/leil-chunkserver.cfg"
	else
		echo "ERROR: Default '${DEFAULT_CONF_SRC_DIR}/leil-chunkserver.cfg' not found. Please check LeilFS package installation."
		exit 1
	fi
fi

# Ensure MASTER_HOST points to the master. Without an override, a fresh
# configuration uses 'master', the hostname of the service container
# running the master, and an existing one is left as it is.
if [ -n "${MASTER_HOST}" ]; then
    echo "Setting MASTER_HOST to '${MASTER_HOST}' in leil-chunkserver.cfg"
    sed -i '/^[[:space:]]*MASTER_HOST[[:space:]]*=/d' "${TARGET_CONF_DIR}/leil-chunkserver.cfg"
    echo "MASTER_HOST = ${MASTER_HOST}" >> "${TARGET_CONF_DIR}/leil-chunkserver.cfg"
elif ! grep -q '^[[:space:]]*MASTER_HOST[[:space:]]*=' "${TARGET_CONF_DIR}/leil-chunkserver.cfg" \
    && grep -q '^# *MASTER_HOST *= *sfsmaster' "${TARGET_CONF_DIR}/leil-chunkserver.cfg"; then
    echo "Setting MASTER_HOST to 'master' in leil-chunkserver.cfg"
    sed -i 's/^# *MASTER_HOST *= *sfsmaster/MASTER_HOST = master/' "${TARGET_CONF_DIR}/leil-chunkserver.cfg"
fi

# Always ensure a base leil-hdd.cfg is present, copy from default if not there.
# The script will then overwrite it with detected/configured HDDs.
if [ ! -f "${TARGET_CONF_DIR}/leil-hdd.cfg" ]; then
	echo "'${TARGET_CONF_DIR}/leil-hdd.cfg' not found. Copying default from '${DEFAULT_CONF_SRC_DIR}'..."
	if [ -f "${DEFAULT_CONF_SRC_DIR}/leil-hdd.cfg" ]; then
		cp -v "${DEFAULT_CONF_SRC_DIR}/leil-hdd.cfg" "${TARGET_CONF_DIR}/leil-hdd.cfg"
	else
		# If no default, create an empty one, as chunkserver might be ok with it or we'll populate it.
		echo "WARNING: Default '${DEFAULT_CONF_SRC_DIR}/leil-hdd.cfg' not found. Creating an empty one."
		touch "${TARGET_CONF_DIR}/leil-hdd.cfg"
	fi
fi

echo "Detecting and configuring HDD paths from /mnt/hdd* ..."
CONFIGURED_HDD_PATHS=()

# Use process substitution to read find's output in the current shell context
# This ensures CONFIGURED_HDD_PATHS is modified in the main shell, not a subshell.
while IFS= read -r -d $'\0' hdd_path; do
	if [ -z "${hdd_path}" ]; then # Skip if path is empty (should not happen with find -print0)
		continue
	fi
	
	echo "Processing potential HDD path: '${hdd_path}'"

	# Check if it's a mount point to provide appropriate info/warning
	if findmnt -M "${hdd_path}" >/dev/null 2>&1; then
		echo "INFO: '${hdd_path}' is a mount point. Assuming persistent storage provided by user."
	else
		echo "WARNING: '${hdd_path}' is not a mount point. Using as volatile storage. Data in this path WILL BE LOST when the container stops."
	fi
	
	CONFIGURED_HDD_PATHS+=("${hdd_path}")
done < <(find /mnt -maxdepth 1 -type d -name "hdd*" -print0 2>/dev/null || true)


if [ ${#CONFIGURED_HDD_PATHS[@]} -eq 0 ]; then
	echo "INFO: No HDD paths matching /mnt/hdd* were found or configured. Chunkserver will start without pre-configured disks. leil-hdd.cfg will be minimal."
	# Create an empty leil-hdd.cfg or ensure it's empty if no HDDs found
	# The default example leil-hdd.cfg might contain example paths, so we clear it.
	echo "# No /mnt/hdd* paths found or configured." > "${TARGET_CONF_DIR}/leil-hdd.cfg"
	echo "# Chunkserver will start without disks, or use internal defaults if any." >> "${TARGET_CONF_DIR}/leil-hdd.cfg"
else
	echo "Updating '${TARGET_CONF_DIR}/leil-hdd.cfg' with configured HDD paths..."
	# Clear the leil-hdd.cfg and add the detected/created paths
	> "${TARGET_CONF_DIR}/leil-hdd.cfg"
	for hdd_path in "${CONFIGURED_HDD_PATHS[@]}"; do
		echo "${hdd_path}" >> "${TARGET_CONF_DIR}/leil-hdd.cfg"
	done
fi
echo "Current leil-hdd.cfg content:"
cat "${TARGET_CONF_DIR}/leil-hdd.cfg"

mkdir -p "${TARGET_DATA_DIR}"

echo "Setting final ownership for LeilFS directories and HDD paths to '${SAUNAFS_USER}'..."
chown_if_needed "${TARGET_CONF_DIR}"
chown_if_needed "${TARGET_DATA_DIR}"

# Only chown paths that were actually configured and exist
if [ ${#CONFIGURED_HDD_PATHS[@]} -gt 0 ]; then
	for hdd_path in "${CONFIGURED_HDD_PATHS[@]}"; do
		if [ -d "${hdd_path}" ]; then
			chown_if_needed "${hdd_path}"
		else
			echo "WARNING: HDD path '${hdd_path}' configured but directory does not exist. Skipping chown."
		fi
	done
fi

echo "Starting LeilFS Chunkserver..."
# Consider using su-exec to drop privileges to saunafs user if leil-chunkserver doesn't do it itself
# exec su-exec "${SAUNAFS_USER}" leil-chunkserver -d -u
exec leil-chunkserver -d -u
