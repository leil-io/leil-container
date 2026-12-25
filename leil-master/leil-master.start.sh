#! /bin/bash

set -e # Exit immediately if a command exits with a non-zero status.

TARGET_CONF_DIR="/etc/leil"
DEFAULT_CONF_SRC_DIR="/usr/share/doc/saunafs-master/examples"
TARGET_DATA_DIR="/var/lib/leil"
# The pristine empty metadata the Dockerfile moved out of the data directory:
# metadata.sfs.empty up to LeilFS 5.13, metadata.leil.empty from 5.14 on
IMAGE_METADATA_TEMPLATE_PATH="$(ls /opt/leil/templates/metadata.*.empty)"
# The metadata file it becomes: metadata.sfs or metadata.leil
METADATA_FILE="$(basename "${IMAGE_METADATA_TEMPLATE_PATH%.empty}")"
SAUNAFS_USER="saunafs"
# An empty data directory is only initialized when this is 1. Without it, an
# empty directory is taken for a wrong or missing volume: a master started on
# new metadata would serve an empty file system.
CREATE_EMPTY_METADATA="${CREATE_EMPTY_METADATA:-0}"

# Checked before anything is written to the volumes
mkdir -p "${TARGET_DATA_DIR}"
if [ ! "$(ls -A "${TARGET_DATA_DIR}")" ] && [ "${CREATE_EMPTY_METADATA}" != "1" ]; then
	echo "ERROR: '${TARGET_DATA_DIR}' is empty. Mount the directory that holds the metadata, or set CREATE_EMPTY_METADATA=1 to start a new file system."
	exit 1
fi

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
if [ ! "$(ls -A "${TARGET_DATA_DIR}")" ]; then
	echo "Target data directory '${TARGET_DATA_DIR}' is empty. Initializing '${METADATA_FILE}' from image template '${IMAGE_METADATA_TEMPLATE_PATH}'..."
	cp -v "${IMAGE_METADATA_TEMPLATE_PATH}" "${TARGET_DATA_DIR}/${METADATA_FILE}"
	echo "'${METADATA_FILE}' initialized."
else
	echo "Target data directory '${TARGET_DATA_DIR}' is not empty. Skipping '${METADATA_FILE}' initialization."
fi

# Handle potential lock file from a previous unclean shutdown. From
# LeilFS 5.14 on it is metadata.leil.lock; a data directory that still has the
# old file names keeps metadata.sfs.lock.
STALE_LOCK_FOUND=0
for lock in "${TARGET_DATA_DIR}/metadata.sfs.lock" "${TARGET_DATA_DIR}/metadata.leil.lock"; do
	if [ -f "${lock}" ]; then
		echo "Stale '${lock}' found."
		echo "Removing '${lock}'..."
		rm -f "${lock}"
		STALE_LOCK_FOUND=1
	fi
done
if [ "${STALE_LOCK_FOUND}" = 1 ]; then
	echo "Attempting recovery using 'leil-metarestore -a'..."
	leil-metarestore -a # This command should handle its own errors or messages.
	echo "Recovery attempt finished."
fi

echo "Setting final ownership for '${TARGET_CONF_DIR}' and '${TARGET_DATA_DIR}' to '${SAUNAFS_USER}'..."
chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${TARGET_CONF_DIR}"
chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${TARGET_DATA_DIR}"

echo "Starting LeilFS Master..."
# Using exec to replace the shell process with leil-master
exec leil-master -d -u
