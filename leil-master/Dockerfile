
ARG BASE_IMAGE=leil-base:ubuntu-24.04
FROM ${BASE_IMAGE}

# Allow version pinning: --build-arg LEILFS_VERSION=5.13.0-1
ARG LEILFS_VERSION=""
LABEL io.leil.leilfs.version="${LEILFS_VERSION}"
RUN apt-get update && \
	if [ -z "$LEILFS_VERSION" ]; then \
		apt-get install -y saunafs-master saunafs-adm; \
	else \
		apt-get install -y saunafs-master="$LEILFS_VERSION" saunafs-adm="$LEILFS_VERSION"; \
	fi && \
	apt-get clean && \
	rm -rf /var/lib/apt/lists/*

# Define a non-volume-mapped path for templates
ENV SAUNAFS_TEMPLATE_DIR=/opt/leil/templates

# The empty metadata file is metadata.leil.empty, or metadata.sfs.empty in
# older packages; the template keeps its name
RUN mkdir -p ${SAUNAFS_TEMPLATE_DIR} && \
	if [ -e /var/lib/leil/metadata.leil.empty ]; then \
		cp /var/lib/leil/metadata.leil.empty ${SAUNAFS_TEMPLATE_DIR}/; \
	else \
		cp /var/lib/leil/metadata.sfs.empty ${SAUNAFS_TEMPLATE_DIR}/; \
	fi

COPY leil-master.start.sh /leil-master.start.sh
RUN chmod +x /leil-master.start.sh

EXPOSE 9419 9420 9421

CMD ["/leil-master.start.sh"]
