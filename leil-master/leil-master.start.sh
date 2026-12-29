#! /bin/bash

set -e # Exit immediately if a command exits with a non-zero status.

TARGET_CONF_DIR="/etc/leil"
DEFAULT_CONF_SRC_DIR="/usr/share/doc/saunafs-master/examples"
TARGET_DATA_DIR="/var/lib/leil"
# The pristine empty metadata the Dockerfile copied into the image:
# metadata.leil.empty, or metadata.sfs.empty with older packages. A new
# master is seeded under the matching name.
if [ -e /opt/leil/templates/metadata.leil.empty ]; then
	METADATA_FILE="metadata.leil"
else
	METADATA_FILE="metadata.sfs"
fi
IMAGE_METADATA_TEMPLATE_PATH="/opt/leil/templates/${METADATA_FILE}.empty"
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

echo "Ensuring LeilFS Master directories and configurations..."

mkdir -p "${TARGET_CONF_DIR}"

# Check if main config file exists, if not, copy all defaults
if [ ! -f "${TARGET_CONF_DIR}/leil-master.cfg" ]; then
	echo "'${TARGET_CONF_DIR}/leil-master.cfg' not found. Copying default configurations from '${DEFAULT_CONF_SRC_DIR}'..."
	if [ -d "${DEFAULT_CONF_SRC_DIR}" ] && [ "$(ls -A "${DEFAULT_CONF_SRC_DIR}")" ]; then
		cp -av "${DEFAULT_CONF_SRC_DIR}/." "${TARGET_CONF_DIR}/"
		echo "Default configurations copied."
	else
		echo "ERROR: Default configuration source directory '${DEFAULT_CONF_SRC_DIR}' is empty or does not exist. Check package installation and unminimize."
		exit 1
	fi
else
	echo "Existing '${TARGET_CONF_DIR}/leil-master.cfg' found."
fi

mkdir -p "${TARGET_DATA_DIR}"

# Initialize the metadata from the image's template if the data directory (volume) is empty.
# A master with existing metadata keeps its file names: LeilFS keeps using
# metadata.sfs until the files are renamed by hand.
if [ ! "$(ls -A "${TARGET_DATA_DIR}")" ]; then
	echo "Target data directory '${TARGET_DATA_DIR}' is empty. Initializing '${METADATA_FILE}' from image template '${IMAGE_METADATA_TEMPLATE_PATH}'..."
	cp -v "${IMAGE_METADATA_TEMPLATE_PATH}" "${TARGET_DATA_DIR}/${METADATA_FILE}"
	echo "'${METADATA_FILE}' initialized."
else
	echo "Target data directory '${TARGET_DATA_DIR}' is not empty. Skipping metadata initialization."
fi

# Handle potential lock file from a previous unclean shutdown, named
# metadata.leil.lock or metadata.sfs.lock after the master's data files
stale_lock_found=""
for lock in metadata.leil.lock metadata.sfs.lock; do
	if [ -f "${TARGET_DATA_DIR}/${lock}" ]; then
		echo "Stale '${TARGET_DATA_DIR}/${lock}' found."
		echo "Removing '${TARGET_DATA_DIR}/${lock}'..."
		rm -f "${TARGET_DATA_DIR}/${lock}"
		stale_lock_found=1
	fi
done
if [ -n "${stale_lock_found}" ]; then
	echo "Attempting recovery using 'leil-metarestore -a'..."
	leil-metarestore -a # This command should handle its own errors or messages.
	echo "Recovery attempt finished."
fi

echo "Setting final ownership for '${TARGET_CONF_DIR}' and '${TARGET_DATA_DIR}' to '${SAUNAFS_USER}'..."
chown_if_needed "${TARGET_CONF_DIR}"
chown_if_needed "${TARGET_DATA_DIR}"

echo "Starting LeilFS Master..."
# Using exec to replace the shell process with leil-master
exec leil-master -d -u
