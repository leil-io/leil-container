#! /bin/bash

set -e # Exit on error

# How long to wait for the master to accept the mount; 0 does not wait.
MASTER_WAIT_SECONDS="${MASTER_WAIT_SECONDS:-180}"

# What leil-mount prints when it cannot reach the master
MASTER_NOT_REACHED="Can't initialize connection with master server|can't resolve master hostname"

# The master may not answer yet: it is still starting, or the floating IP has
# not reached the new leader. Wait for it with a throwaway mount that takes
# the same arguments, so that the real leil-mount can still be PID 1.
function wait_for_master() {
	local probe log pid="" deadline mounted
	probe="$(mktemp -d)"
	log="$(mktemp)"
	deadline=$(( SECONDS + MASTER_WAIT_SECONDS ))

	# Stops the throwaway mount, whether it is mounted or still connecting
	function stop_probe() {
		if [ -n "${pid}" ]; then
			kill -TERM "${pid}" 2>/dev/null || true
			wait "${pid}" 2>/dev/null || true
		fi
		if mountpoint -q "${probe}"; then
			umount "${probe}" || true
		fi
	}

	# Bash is PID 1 while it waits, and PID 1 ignores a SIGTERM it does not
	# handle: without this, stopping the container would have to kill it.
	trap 'stop_probe; rmdir "${probe}" 2>/dev/null || true; rm -f "${log}"; exit 143' TERM INT

	while true; do
		leil-mount -f "${probe}" "${@}" >"${log}" 2>&1 &
		pid=$!
		# Until it is mounted, leil-mount gave up, or the time is up
		while kill -0 "${pid}" 2>/dev/null && ! mountpoint -q "${probe}" &&
			[ "${SECONDS}" -lt "${deadline}" ]; do
			sleep 0.2
		done
		mounted=false
		if mountpoint -q "${probe}"; then
			mounted=true
		fi
		stop_probe
		if "${mounted}"; then
			break
		fi
		if [ "${SECONDS}" -ge "${deadline}" ]; then
			echo "The master did not accept the mount within ${MASTER_WAIT_SECONDS} seconds."
			break
		fi
		# Waiting does not help against a wrong option: leave that to the
		# real mount, which reports it and exits.
		if ! grep -qE "${MASTER_NOT_REACHED}" "${log}"; then
			echo "The mount fails for another reason than the master. Not waiting for it."
			break
		fi
		echo "The master does not accept the mount yet. Trying again..."
		sleep 2
	done

	trap - TERM INT
	rmdir "${probe}" 2>/dev/null || true
	rm -f "${log}"
}

# There is nothing to wait for with a throwaway mount when leil-mount is asked
# for its help or version, which it prints without mounting, or when it is to
# ask for a password, which only the real mount can do.
function starts_without_waiting() {
	local arg option options
	for arg in "${@}"; do
		case "${arg}" in
			-h | --help | -V | --version | -p | --password) return 0 ;;
		esac
		# askpassword among the mount options: '-o a,b', or '-oa,b'
		IFS=, read -ra options <<< "${arg#-o}"
		for option in "${options[@]}"; do
			if [ "${option}" = askpassword ]; then
				return 0
			fi
		done
	done
	return 1
}

function start_client() {
	MOUNTPOINT=${1}
	mkdir -p "${MOUNTPOINT}"
	if [ "${MASTER_WAIT_SECONDS}" -gt 0 ] && ! starts_without_waiting "${@}"; then
		wait_for_master "${@:2}"
	fi
	# The leil-mount command will be run with all provided arguments.
	# The -f flag keeps it in the foreground, which is typical for containerized services.
	# exec makes it PID 1, so it receives SIGTERM on container stop and unmounts cleanly.
	exec leil-mount -f "${@}"
}

# Call start_client with all script arguments
start_client "${@}"
