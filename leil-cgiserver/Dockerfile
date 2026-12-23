
ARG BASE_IMAGE=leil-base:ubuntu-24.04
FROM ${BASE_IMAGE}

# Allow version pinning: --build-arg LEILFS_VERSION=5.13.0-1
ARG LEILFS_VERSION=""
LABEL io.leil.leilfs.version="${LEILFS_VERSION}"
RUN apt-get update && \
	if [ -z "$LEILFS_VERSION" ]; then \
		apt-get install -y saunafs-cgiserv; \
	else \
		apt-get install -y saunafs-cgiserv="$LEILFS_VERSION"; \
	fi && \
	apt-get clean && \
	rm -rf /var/lib/apt/lists/*

# The CGI server only serves pages and talks to the master over the network
USER nobody

CMD ["/usr/bin/python3", "/usr/sbin/leil-cgiserver", "-v", "-P", "9425"]
