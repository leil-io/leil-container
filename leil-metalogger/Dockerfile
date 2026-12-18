ARG BASE_IMAGE=leil-base:ubuntu-24.04
FROM ${BASE_IMAGE}

# Allow version pinning: --build-arg LEILFS_VERSION=5.13.0-1
ARG LEILFS_VERSION=""
LABEL io.leil.leilfs.version="${LEILFS_VERSION}"
RUN apt-get update && \
	if [ -z "$LEILFS_VERSION" ]; then \
		apt-get install -y saunafs-metalogger; \
	else \
		apt-get install -y saunafs-metalogger="$LEILFS_VERSION"; \
	fi && \
	apt-get clean && \
	rm -rf /var/lib/apt/lists/*

COPY leil-metalogger.start.sh leil-metalogger.start.sh
RUN chmod +x leil-metalogger.start.sh

CMD ["./leil-metalogger.start.sh"]
