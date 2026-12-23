#! /bin/bash

set -e # Exit immediately if a command exits with a non-zero status.

TARGET_CONF_DIR="/etc/leil"
DEFAULT_CONF_SRC_DIR="/usr/share/doc/saunafs-chunkserver/examples"
TARGET_DATA_DIR="/var/lib/leil" # For chunkserver's own operational data/logs, if any
SAUNAFS_USER="saunafs"
# Master address, e.g. the uRaft floating IP of an HA cluster. When set,
# it replaces the address in the configuration on every start.
MASTER_HOST="${MASTER_HOST:-}"
# The directories of a disk list written by the operator must be mounted,
# unless this is 1.
ALLOW_UNMOUNTED_DISKS="${ALLOW_UNMOUNTED_DISKS:-0}"

CONFIGURED_HDD_PATHS=()

# chunkserver_cfg_value <NAME>: prints the value the chunkserver reads for a
# setting of leil-chunkserver.cfg, or nothing. As in its parser, the value
# ends at the end of the line or at a tab, only a comment may follow it, and
# the last valid definition counts.
function chunkserver_cfg_value() {
	local LC_ALL=C
	local definition="^[[:space:]]*${1}[[:space:]]*=[[:space:]]*([ -~]*)(.*)\$"
	local line value found=""
	while IFS= read -r line || [ -n "${line}" ]; do
		[[ "${line}" =~ ${definition} ]] || continue
		value="${BASH_REMATCH[1]}"
		[[ "${BASH_REMATCH[2]}" =~ ^[[:space:]]*(#.*)?$ ]] || continue
		# Without the spaces at its end
		value="${value%"${value##*[! ]}"}"
		[ -n "${value}" ] || continue
		found="${value}"
	done < "${TARGET_CONF_DIR}/leil-chunkserver.cfg"
	echo "${found}"
}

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

# The chunkserver reads its disks from the file that HDD_CONF_FILENAME names
# in leil-chunkserver.cfg, by default leil-hdd.cfg.
DEFAULT_HDD_CFG="${TARGET_CONF_DIR}/leil-hdd.cfg"
HDD_CFG="$(chunkserver_cfg_value HDD_CONF_FILENAME)"
HDD_CFG="${HDD_CFG:-${DEFAULT_HDD_CFG}}"
# The chunkserver would look for a relative name in its data directory, and
# this script cannot tell which file it will find there.
if [[ "${HDD_CFG}" != /* ]]; then
	echo "ERROR: HDD_CONF_FILENAME names '${HDD_CFG}', a relative path. Give the full path of the file."
	exit 1
fi

# Another file than leil-hdd.cfg, and a leil-hdd.cfg that lists anything other
# than /mnt/hdd* directories, were written by the operator. Such a list is
# used as it is, and its disks keep their owner: this script only manages the
# list it could have written itself, which has no directories below /mnt/hdd*
# either.
if [ "${HDD_CFG}" != "${DEFAULT_HDD_CFG}" ] && [ ! -f "${HDD_CFG}" ]; then
	echo "WARNING: cannot read '${HDD_CFG}', which HDD_CONF_FILENAME names. Leaving the disks as they are."
elif [ "${HDD_CFG}" != "${DEFAULT_HDD_CFG}" ] ||
	grep -vE '^[[:space:]]*(#|$)' "${HDD_CFG}" | grep -qvE '^[[:space:]]*/mnt/hdd[^[:space:]|/]*[[:space:]]*$'; then
	echo "'${HDD_CFG}' lists disks of its own. Keeping it and leaving the disks as they are."

	# A chunkserver that starts before a disk is mounted finds an empty
	# directory, and reports the chunks of that disk as missing. Each line
	# reads '[*][prefix:]/metadata/path[ | /data/path]', and is split the way
	# the chunkserver splits it: at the first ' | '.
	unmounted=()
	relative=()
	while IFS= read -r line; do
		entry="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s/^\*//; s/^[A-Za-z0-9_]+://' <<< "${line}")"
		if [[ "${entry}" == *" | "* ]]; then
			meta_path="${entry%%" | "*}"
			data_path="${entry#*" | "}"
		else
			meta_path="${entry}"
			data_path="${entry}"
		fi
		# The chunkserver ignores a line without a path
		if [ -z "${meta_path}" ] || [ -z "${data_path}" ]; then
			continue
		fi
		# The chunkserver looks for a relative path in its data directory,
		# where this script cannot check it.
		if [[ "${meta_path}" != /* ]] || [[ "${data_path}" != /* ]]; then
			relative+=("${entry}")
			continue
		fi

		if ! findmnt -M "${data_path}" >/dev/null 2>&1; then
			unmounted+=("${data_path}")
		fi

		# The chunks of a disk are found through its metadata directory.
		# Several disks may keep theirs on one file system, so a directory
		# below a mount point will do.
		if [ "${meta_path}" != "${data_path}" ]; then
			meta_mount=""
			if [ -d "${meta_path}" ]; then
				meta_mount="$(findmnt -n -o TARGET -T "${meta_path}" 2>/dev/null | tail -n 1)"
			fi
			if [ -z "${meta_mount}" ] || [ "${meta_mount}" = "/" ]; then
				unmounted+=("${meta_path}")
			fi
		fi
	done < <(grep -vE '^[[:space:]]*(#|$)' "${HDD_CFG}")

	if [ ${#relative[@]} -gt 0 ]; then
		if [ "${ALLOW_UNMOUNTED_DISKS}" = "1" ]; then
			echo "WARNING: relative paths, not checked: ${relative[*]}"
		else
			echo "ERROR: these entries of '${HDD_CFG}' have relative paths, which cannot be checked: ${relative[*]}"
			echo "Give the full paths, or set ALLOW_UNMOUNTED_DISKS=1 to start without the check."
			exit 1
		fi
	fi
	if [ ${#unmounted[@]} -gt 0 ]; then
		if [ "${ALLOW_UNMOUNTED_DISKS}" = "1" ]; then
			echo "WARNING: not mounted, used as plain directories: ${unmounted[*]}"
		else
			echo "ERROR: these directories of '${HDD_CFG}' are not mounted: ${unmounted[*]}"
			echo "Mount the disks, or set ALLOW_UNMOUNTED_DISKS=1 if they are meant to be plain directories."
			exit 1
		fi
	fi
else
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
fi
if [ -f "${HDD_CFG}" ]; then
	echo "Current content of '${HDD_CFG}':"
	cat "${HDD_CFG}"
fi

mkdir -p "${TARGET_DATA_DIR}"

echo "Setting final ownership for LeilFS directories and HDD paths to '${SAUNAFS_USER}'..."
chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${TARGET_CONF_DIR}"
chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${TARGET_DATA_DIR}"

# Only chown paths that were actually configured and exist
if [ ${#CONFIGURED_HDD_PATHS[@]} -gt 0 ]; then
	for hdd_path in "${CONFIGURED_HDD_PATHS[@]}"; do
		if [ -d "${hdd_path}" ]; then
			chown -R "${SAUNAFS_USER}:${SAUNAFS_USER}" "${hdd_path}"
		else
			echo "WARNING: HDD path '${hdd_path}' configured but directory does not exist. Skipping chown."
		fi
	done
fi

echo "Starting LeilFS Chunkserver..."
# Consider using su-exec to drop privileges to saunafs user if leil-chunkserver doesn't do it itself
# exec su-exec "${SAUNAFS_USER}" leil-chunkserver -d -u
exec leil-chunkserver -d -u
