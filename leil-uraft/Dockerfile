ARG BASE_IMAGE=leil-base:ubuntu-24.04
FROM ${BASE_IMAGE}

# Allow version pinning: --build-arg LEILFS_VERSION=5.13.0-1
ARG LEILFS_VERSION=""
LABEL io.leil.leilfs.version="${LEILFS_VERSION}"
RUN apt-get update && \
	if [ -z "$LEILFS_VERSION" ]; then \
		apt-get install -y saunafs-master saunafs-uraft saunafs-adm; \
	else \
		apt-get install -y saunafs-master="$LEILFS_VERSION" \
			saunafs-uraft="$LEILFS_VERSION" saunafs-adm="$LEILFS_VERSION"; \
	fi && \
	# Tools leil-uraft-helper calls without declaring them as dependencies,
	# plus busybox syslogd, as uraft and the helper only log through syslog
	apt-get install -y --no-install-recommends \
		iproute2 iputils-arping procps psmisc sudo busybox-static && \
	apt-get clean && \
	rm -rf /var/lib/apt/lists/*

# Define a non-volume-mapped path for templates
ENV SAUNAFS_TEMPLATE_DIR=/opt/leil/templates

# The empty metadata of the package is moved, not copied: left in
# /var/lib/leil it makes the data directory of a container without a volume,
# and of a new named volume, which Docker fills from the image, look used, so
# the start script would never initialize it. The file is metadata.sfs.empty
# up to LeilFS 5.13 and metadata.leil.empty from 5.14 on.
RUN mkdir -p ${SAUNAFS_TEMPLATE_DIR} && \
	mv /var/lib/leil/metadata.*.empty ${SAUNAFS_TEMPLATE_DIR}/ && \
	[ -z "$(ls -A /var/lib/leil)" ]

COPY leil-uraft.start.sh /leil-uraft.start.sh
RUN chmod +x /leil-uraft.start.sh

EXPOSE 9419 9420 9421 9427/udp 9428

CMD ["/leil-uraft.start.sh"]
