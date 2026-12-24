# leil-container
Experimental container-based deployment cluster for [LeilFS](https://github.com/leil-io/leilfs)

The ultimate goal of this repository is to bring all the advantages of containers into LeilFS project.

## Official Docker Images

LeilFS container images are published on Docker Hub under the [leilfs](https://hub.docker.com/u/leilfs) namespace.

**To pull the images:**

```
docker pull leilfs/leil-master:<version>-ubuntu-<distro>
docker pull leilfs/leil-metalogger:<version>-ubuntu-<distro>
docker pull leilfs/leil-cgiserver:<version>-ubuntu-<distro>
docker pull leilfs/leil-chunkserver:<version>-ubuntu-<distro>
docker pull leilfs/leil-client:<version>-ubuntu-<distro>
docker pull leilfs/leil-uraft:<version>-ubuntu-<distro>
docker pull leilfs/leil-nfs-ganesha:<version>-ubuntu-<distro>
```

Replace `<version>` (e.g. `5.13.0-1`) and `<distro>` (e.g. `26.04`, `24.04`, or `22.04`) as needed.

Example:

```
docker pull leilfs/leil-master:5.9.0-1-ubuntu-24.04
```

**Moving tags:**

Every component also has two tags that follow new releases (Ubuntu 24.04 based):

- `stable` – the newest build of the latest final release.
- `latest` – the newest build of the latest release, including release
  candidates. It equals `stable` unless a newer release candidate exists.

```
docker pull leilfs/leil-master:stable
```

`publish.sh` moves these tags when publishing for Ubuntu 24.04, and never
moves them back to an older LeilFS version. Experimental builds never move them.

## Warning - about testing and educational usage only

This project was created for making fast DEMOs and playground purpose.

**It should NOT be used for production data!**

## Requirements

Project requires `docker` and `docker-compose`

Also some (`1GB`) free space on hdd is recommended for efficient simulation of storage replication.

## Multi-Ubuntu Build & Tagging

This project supports building and running for Ubuntu 22.04, 24.04, and 26.04. All images are tagged with both the LeilFS version and the Ubuntu version for clarity (e.g. `leil-master:5.13.0-1-ubuntu-24.04`).

The images need LeilFS 5.13 or later: they use the `/etc/leil`, `/var/lib/leil`
and `/opt/leil` directories that LeilFS 5.13 introduced, so a build that pins
an older `LEILFS_VERSION` fails. To run images of an older release, pull them
from Docker Hub.

### Build base images for all Ubuntu versions

```sh
# Ubuntu 26.04 (resolute)
docker build -t leil-base:ubuntu-26.04 --build-arg BASE_IMAGE=ubuntu:26.04 ./leil-base
# Ubuntu 24.04 (noble)
docker build -t leil-base:ubuntu-24.04 --build-arg BASE_IMAGE=ubuntu:24.04 ./leil-base
# Ubuntu 22.04 (jammy)
docker build -t leil-base:ubuntu-22.04 --build-arg BASE_IMAGE=ubuntu:22.04 ./leil-base
```

### Build and run the full stack for a specific Ubuntu version

```sh
# For Ubuntu 26.04, latest LeilFS version (default)
TAG_SUFFIX=ubuntu-26.04 BASE_IMAGE=leil-base:ubuntu-26.04 docker compose up --build

# For Ubuntu 26.04, pin all components to LeilFS version 5.13.0-1
LEILFS_VERSION=5.13.0-1 TAG_SUFFIX=ubuntu-26.04 BASE_IMAGE=leil-base:ubuntu-26.04 docker compose up --build

# For Ubuntu 24.04, latest LeilFS version (default)
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 docker compose up --build

# For Ubuntu 24.04, pin all components to LeilFS version 5.13.0-1
LEILFS_VERSION=5.13.0-1 TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 docker compose up --build

# For Ubuntu 22.04, latest LeilFS version (default)
TAG_SUFFIX=ubuntu-22.04 BASE_IMAGE=leil-base:ubuntu-22.04 docker compose up --build

# For Ubuntu 22.04, pin all components to LeilFS version 5.13.0-1
LEILFS_VERSION=5.13.0-1 TAG_SUFFIX=ubuntu-22.04 BASE_IMAGE=leil-base:ubuntu-22.04 docker compose up --build
```

All images will be tagged as e.g. `leil-master:5.13.0-1-ubuntu-24.04`, `leil-client:latest-ubuntu-22.04`, etc.

To stop and clean up:
```sh
docker compose down
```


To see all built images:
```sh
docker images | grep leil
```

---

## Usage

Clone the repository:

```shell
git clone https://github.com/leil-io/leil-container.git
cd leil-container
```

Builds use the public LeilFS APT repository and do not require credentials.

See the section above for multi-Ubuntu build and tagging instructions.

### Build and Run with Docker
> **Note:**  
> On some systems buildx docker plugin may need to be install prior following step. eg. ubuntu require
> ```shell
> sudo apt install -y docker-buildx
> ```

```shell
# Build the shared base image (no credentials required)
docker build \
  -f leil-base/Dockerfile \
  -t leil-base:ubuntu-24.04 --build-arg BASE_IMAGE=ubuntu:24.04 leil-base/

# Build and start all services
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 docker compose up --build
```

### Build and Run with Podman

If you previously created a `./volumes` folder while using Docker, please delete it before deploying with Podman. This prevents permission issues that can occur due to differences in how Docker and Podman handle volume ownership.

```shell
# Build the shared base image (no credentials required)
podman build \
  -f leil-base/Dockerfile \
  -t leil-base:ubuntu-24.04 --build-arg BASE_IMAGE=ubuntu:24.04 leil-base/

# Build and start all services
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 podman-compose up --build
```

Visit [http://localhost:29425/leil.cgi?masterhost=master&masterport=9421](http://localhost:29425/leil.cgi?masterhost=master&masterport=9421) to access the LeilFS CGI.

## Smoke Test

`ci/smoke-test.sh` starts the cluster from built images, writes a file with
goal 2, restarts the cluster, and checks that the file kept its content. It
also checks that the CGI server lists all chunkservers, that the
metalogger receives changelogs, that NFS-Ganesha serves LeilFS over NFSv4
(files read the same through NFS as through the LeilFS client, both ways,
and a gateway without `NFS_CLIENTS` serves them read-only),
and that the client unmounts when its container stops, including a client
whose mount is shared with the host (see
[Client Mount on the Host](#client-mount-on-the-host)). That last check is
skipped when the host cannot see container mounts: when the mount holding
`$TMPDIR` is not shared, or under Docker Desktop. GitHub Actions runs it for
Ubuntu 22.04, 24.04 and 26.04 on every pull request and push to `main`,
pinned to the LeilFS version and repository in `.github/workflows/ci.yml`,
and weekly with the newest packages from that repository.

To run it locally, build the base image as shown above and start from empty
`volumes/` directories:

```sh
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 docker compose build
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 ci/smoke-test.sh
```

The cluster is left running afterwards; stop it with `docker compose down`.
The test refuses to run on data a previous run left behind. The containers
create `volumes/` as root, so clear it with `sudo rm -rf volumes/*` before
running it again.

`ci/uraft-test.sh` does the same for the uRaft stack: it stops the elected
leader, checks that another node takes over the floating IP, that the file
kept its content and that new files can be written, and that the old leader
rejoins without taking the floating IP back. GitHub Actions runs it after
the smoke test. Stop the default cluster before running it locally, as both
stacks publish the same CGI port.

`publish.sh --smoke-test` runs both tests against the images it builds
before pushing them. `--no-push` stops after building and testing, and
`--push-only` then pushes those same images without rebuilding them.

The **Publish** workflow in GitHub Actions does this for a chosen LeilFS
version, Ubuntu version and channel. Its optional `image_tag` input is
passed to `publish.sh` as `--image-tag`, to publish a build under a shorter
tag than its LeilFS version. Its `publish` checkbox pushes the
images to Docker Hub once the smoke test passes. Publishing runs in the
`docker-hub` environment, which holds the `DOCKERHUB_USERNAME` and
`DOCKERHUB_TOKEN` secrets and, through its protection rules, decides who
may approve a publish and from which branch.

## NFS gateway with NFS-Ganesha

`leil-nfs-ganesha` is an NFS gateway: a LeilFS client, like `leil-client`, that
exports LeilFS over NFS through the LeilFS FSAL (`saunafs-nfs-ganesha`). Like
any LeilFS client, it gets metadata and chunk locations from the master and
reads and writes file data directly on the chunkservers, so it must reach the
master (port 9421) and every chunkserver at the address and data port (9422
by default) it registers with the master. Wherever it can, it serves any
cluster, whether the cluster runs from these images or from the packages, on
any machine with Docker, inside or outside the cluster. Chunkservers on a
Docker bridge register their private bridge addresses, so a gateway outside
that bridge cannot reach them. It keeps no data, only the NFS clients'
recovery state, so gateways can be added or replaced freely.

The FSAL only loads into the NFS-Ganesha release it was built against, which
Ubuntu does not ship, so the image builds that release from source, the way
LeilFS itself builds it: from `tests/ci_build/ganesha` of the same LeilFS
release (its tag in [leil-io/leilfs](https://github.com/leil-io/leilfs), or the
commit an experimental version names), which holds the Ganesha release
(`ganesha.env`), its build dependencies (`ganesha-deps.txt`) and the build with
its CMake options (`build-ganesha.sh`). LeilFS releases before 5.12 do not have
these files, so the image needs LeilFS 5.12 or later. The build stage is
discarded; the image holds Ganesha, the libraries it links against, and the
FSAL of the same LeilFS version as the other images. Use the tag of the
cluster's LeilFS version, and move gateways to a new tag when the cluster is
upgraded.

To serve an existing cluster, run it with the host's network and point it at
the master (the floating IP with uRaft):

```shell
docker run -d --name leil-nfs-ganesha --network host --restart unless-stopped \
  -e MASTER_HOST=<master address or floating IP> \
  -e NFS_CLIENTS=<NFS clients, e.g. 10.0.0.0/24> \
  -v /var/lib/leil-nfs-ganesha:/var/lib/nfs/ganesha \
  leilfs/leil-nfs-ganesha:<version>-ubuntu-<distro>

# On an NFS client
sudo mount -t nfs4 <gateway host>:/ /mnt/leilfs
```

`docker compose up` also starts one in the demo stack, as `leil-nfs-ganesha`,
with the NFS port published on 29049:

```shell
sudo mount -t nfs4 -o port=29049 localhost:/ /mnt/nfs
```

Without a `/etc/ganesha/ganesha.conf` of its own (mount one to change
anything else), the container writes one exporting all of LeilFS from these
environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `MASTER_HOST` | `master` | LeilFS master, or the uRaft floating IP |
| `MASTER_PORT` | `9421` | Its client port |
| `NFS_PROTOCOLS` | `4` | `4`, `3` or `3, 4` |
| `EXPORT_PATH` | `/` | LeilFS directory to export |
| `PSEUDO_PATH` | `/` | Where NFSv4 clients find it |
| `NFS_CLIENTS` | none: read-only for any host | Hosts, IP addresses or networks that may mount read-write, e.g. `10.0.0.0/24, client1`, or `*` for any host |

Root on an NFS client is root in LeilFS, as in the deployment role's
configuration: the LeilFS FSAL creates files as root for squashed users, so
squashing would break writes without protecting anything. Who may write is
therefore set by `NFS_CLIENTS`:

- Not set: any host that reaches port 2049 may mount, read-only. With
  `--network host` that is anything on the gateway's networks, and it can
  still read every file, so set `NFS_CLIENTS` for a real deployment.
- A list: those hosts may mount read-write, and no other host may mount.
- `*`: any host may mount read-write.

When Ganesha cannot create the export, e.g. while the master is unreachable,
the container exits instead of serving NFS without LeilFS, so run it with a
restart policy (`--restart unless-stopped`, as above) to have it retried.

NFSv4 is the default, as it needs nothing but port 2049. NFSv3 also needs
rpcbind (port 111) and MNT (port 20048 in the generated configuration). The
container starts rpcbind unless one already answers, e.g. the host's with
`--network host`. It runs no `rpc.statd`, so NFSv3 clients cannot lock files
(NLM is off); NFSv4 has locking built in.

Keep `/var/lib/nfs/ganesha` on a volume: it holds the state clients reclaim
during the grace period after a restart.

## High Availability with uRaft

`docker-compose.uraft.yml` runs a cluster whose master is replicated on three
`leil-uraft` nodes. uRaft elects one node as master, keeps the others as
shadows, and moves a floating IP (`172.30.0.100`) to whichever node leads.
Chunkservers, metalogger and client all connect to that floating IP.

```shell
TAG_SUFFIX=ubuntu-24.04 BASE_IMAGE=leil-base:ubuntu-24.04 \
  docker compose -f docker-compose.uraft.yml up --build
```

It is a separate project (`leil-uraft`) with its own volumes, so a plain
`docker compose up` never starts it. Do not run both stacks at once, as they
publish the same CGI port.

Check which node leads, and fail it over:

```shell
for n in 1 2 3; do
  docker exec leil-uraft$n leil-admin metadataserver-status localhost 9421
done
docker stop leil-uraft1   # if it is the leader, another node takes over
```

The CGI is at [http://localhost:29425/leil.cgi?masterhost=172.30.0.100&masterport=9421](http://localhost:29425/leil.cgi?masterhost=172.30.0.100&masterport=9421).

Each `leil-uraft` container is configured through environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `URAFT_ID` | required | Position of this node in `URAFT_NODES`, starting at 0 |
| `URAFT_NODES` | required | Comma-separated addresses of all uRaft nodes |
| `URAFT_FLOATING_IP` | required | Address clients use to reach the current master |
| `ADMIN_PASSWORD` | required | Master admin password, used by uRaft to promote shadows |
| `URAFT_FLOATING_NETMASK` | `255.255.255.0` | Netmask of the floating IP |
| `URAFT_FLOATING_IFACE` | `eth0` | Interface that carries the floating IP |
| `URAFT_ELECTOR_MODE` | `0` | `1` makes the node vote only, without running a master |

These settings are written to `leil-uraft.cfg` and `leil-master.cfg` on every
start. The containers need the `NET_ADMIN` capability to move the floating IP.

`leil-master.cfg` keeps the admin password on the volume after the container
is gone, so it is readable only by its owner. The compose file falls back to
the password `leilfs`, a demo credential: set `ADMIN_PASSWORD` for anything
else.

Stopping a container releases the floating IP before it exits. A node that is
killed while leading leaves the address on its interface, which only matters
with `network_mode: host`. In that case, remove it with
`ip addr del <floating-ip>/<prefix> dev <iface>` on that host.

For a cluster across several machines, run one `leil-uraft` container per host
with `network_mode: host`, set `URAFT_FLOATING_IFACE` to the host interface,
and open port 9427 (UDP) between the nodes, plus 9419-9421 (TCP) to the rest
of the cluster. Port 9428 (TCP) serves the uRaft status for monitoring. The
floating IP must be a free address in the subnet shared by all nodes.

On every start, the container gives its configuration and metadata
directories to its own `saunafs` user. That user's uid is assigned when the
image is built and usually differs from the host's, so never mount the data
directory of a master installed on the host: give each container a
directory of its own.

## Client Mount on the Host

The client container can also provide the mount to the host, in place of
a client installed there. Share its mountpoint with the host; this needs a
rootful container engine and a host whose `/` is a shared mount (check
with `findmnt -no PROPAGATION /`):

```shell
docker run -d --name leil-client \
  --network host --device /dev/fuse --cap-add SYS_ADMIN \
  --security-opt apparmor:unconfined \
  -v /mnt/leil:/mnt/leil:rshared \
  leilfs/leil-client:stable /mnt/leil -H <master> -P 9421 -S /
```

On SELinux hosts, add `--security-opt label=disable`.

Stopping the container unmounts `/mnt/leil`. A client killed without the
chance to unmount, by the OOM killer or `docker kill`, leaves a dead mount
on the host ("Transport endpoint is not connected"), and the container
cannot start again until it is removed with `umount -l /mnt/leil`. When
the container runs as a systemd service, running that command before each
start (`ExecStartPre=-/usr/bin/umount -l /mnt/leil`) lets it recover on
its own.

## Chunkserver on Real Disks

By default the chunkserver looks for its disks in `/mnt/hdd*`, which suits a
demonstration. For disks that hold real data, write the disk list yourself.

List the disks in `leil-hdd.cfg`, one per line, by their full paths:

```
/srv/leil/disk01
/srv/leil/disk02
```

Mount the configuration, the data directory and the directory that holds the
mount points of the disks, the last one at the same path as on the host:

```shell
docker run -d --name leil-chunkserver --network host \
  -e MASTER_HOST=<master address or floating IP> \
  -v /etc/leil/chunkserver:/etc/leil \
  -v /var/lib/leil/chunkserver:/var/lib/leil \
  -v /srv/leil:/srv/leil:rslave \
  leilfs/leil-chunkserver:<version>-ubuntu-<distro>
```

The startup script uses such a list as it is and does not change the owner of
the disks. They must already belong to the `saunafs` user of the image; print
its uid and gid with
`docker run --rm --entrypoint id leilfs/leil-chunkserver:<version>-ubuntu-<distro> saunafs`.
A disk with another owner is marked as damaged.

The container refuses to start while a listed disk is not mounted. With a
restart policy, Docker starts it again until the disks are there, so a host
that boots faster than its disks mount does not lose chunks.

## Data Persistence and Initialization

This Docker deployment is designed for ease of use and demonstration.
- **No Pre-committed Data**: The `volumes/` directory is no longer part of this repository.
- **Automatic Initialization**: On first startup, each service (master, metalogger, chunkservers) will automatically:
    - Create necessary configuration files using defaults from the LeilFS packages (found in `/usr/share/doc/saunafs-*/examples/` within the containers).
    - Initialize their respective data directories.
- **Persistent Data**: If you map Docker volumes to the standard LeilFS data and configuration paths (e.g., `/var/lib/leil/`, `/etc/leil/`), your data and custom configurations will persist across container restarts. If these mapped volumes are empty on first start, they will be initialized as described above.
- **Chunkserver Storage**:
    - Chunkservers will look for mount points at `/mnt/hdd001`, `/mnt/hdd002`, etc.
    - If you provide external volumes mounted to these paths in your `docker-compose.yml`, they will be used.
    - If these paths are not externally mounted, the startup script will create them as directories within the container (volatile storage) and issue a warning. This is suitable for testing but not for production data.
    - A `leil-hdd.cfg` that lists anything other than `/mnt/hdd*` directories is yours: the startup script uses it as it is and does not change the owner of those disks. This covers disks mounted elsewhere, a separate metadata path, the `zonefs:` prefix and disks marked for removal with `*`. So is a list in another file that `HDD_CONF_FILENAME` names in `leil-chunkserver.cfg`, which has to be a full path.
    - With such a list, the chunkserver refuses to start while one of the data directories is not a mount point, or a separate metadata directory is missing or not below a mount point. The directories have to be given by their full paths. A chunkserver that starts before its disks are mounted finds empty directories and reports their chunks as missing. Set `ALLOW_UNMOUNTED_DISKS=1` if the directories are meant to be plain directories.

This setup ensures that you can get a LeilFS cluster running quickly without manual configuration steps, while still allowing for persistent storage and custom configurations when needed.

## Upgrading From Images Before LeilFS 5.13

Since LeilFS 5.13 the images keep the configuration in `/etc/leil` and the
data in `/var/lib/leil`, and both compose files mount
`./volumes/<service>/etc/leil` and `./volumes/<service>/var/lib/leil`.
A checkout that ran older images has its configuration and data under
`./volumes/<service>/etc/saunafs` and `./volumes/<service>/var/lib/saunafs`,
which the compose files no longer mount. Started as is, the master would
find an empty data directory and initialize a new, empty `metadata.sfs`.

Before the first start with the new images, stop the cluster and rename
those directories (the file names inside stay the same). `mv -T` fails
instead of moving the old directory into the new one, if the new images were
already started and created a non-empty `leil` directory; move its contents
by hand in that case:

```sh
docker compose down
for dir in volumes/*/etc/saunafs volumes/*/var/lib/saunafs; do
	[ -d "$dir" ] && sudo mv -T "$dir" "${dir%saunafs}leil"
done
```

Use `docker compose -f docker-compose.uraft.yml down` instead for the uRaft
cluster; the loop covers its `volumes/leil-uraft*` directories as well.

## Cleaning Up Data

If you have used Docker named volumes or host-mounted directories (e.g., by customizing `docker-compose.yml` to map local paths like `./volumes/master/data:/var/lib/leil`), your LeilFS data will persist even after containers are stopped and removed.

To completely reset the LeilFS environment and start fresh, you will need to remove this persistent data. 

- **If using Docker named volumes**: You can list them with `docker volume ls` and remove them with `docker volume rm <volume_name>`.
- **If using host-mounted directories**: For example, if you created a local `volumes` directory in your project and mapped subdirectories from it (e.g., `volumes/master/data`, `volumes/chunkserver1/hdd001`, etc.), you would need to manually delete these local directories. 

  **Example for host-mounted `./volumes/` directory:**
  If you had a structure like:
  ```
  your-project-root/
    docker-compose.yml
    volumes/
      master/
        etc/
        var_lib/
      chunkserver1/
        hdd001/
        hdd002/
      ...
  ```
  You would remove the data by deleting the `volumes` directory from your host machine:
  ```shell
  # WARNING: This command permanently deletes data!
  # Ensure you are in your project root and understand the consequences.
  sudo rm -r ./volumes
  ```
  **Be extremely careful with `rm -r` commands.** Double-check the path to ensure you are deleting the correct directory. Incorrect usage can lead to irreversible data loss on your system.

After cleaning up persistent data, the next `docker compose up` will re-initialize everything from scratch using the default configurations.
