#!/bin/bash
set -e


usage() {
  echo "Usage: $0 --leilfs-version <version> --distro <distro> [--hub-user <dockerhub-user>] [--channel <stable|staging|experimental>] [--image-tag <tag>] [--smoke-test] [--no-push | --push-only]"
  echo "Publishes each component image to its own Docker Hub repository."
  echo "If --hub-user is not provided, defaults to leilfs"
  echo "If --channel is not provided, defaults to stable"
  echo "--image-tag replaces the LeilFS version in the published tags, which keep their channel and distro suffix"
  echo "--smoke-test runs ci/smoke-test.sh and ci/uraft-test.sh against the built images before pushing"
  echo "--no-push builds the images without logging in or pushing"
  echo "--push-only pushes images a previous --no-push run built, without rebuilding them"
  echo "Example: $0 --leilfs-version 5.11.0~rc1-1 --distro 22.04 --channel staging"
  echo "Example with a custom tag: $0 --leilfs-version 5.11.0~2026.09.18~09.59.13~branch~sha-1 --distro 24.04 --channel experimental --image-tag 5.11.0-dev"
  echo "  publishes leil-<component>:5.11.0-dev-experimental-ubuntu-24.04"
  echo "Builds for distro $FLOATING_TAG_DISTRO also move the 'stable' (final releases)"
  echo "and 'latest' (final releases and release candidates) tags, unless they"
  echo "already point to a newer LeilFS version."
  exit 1
}

require_value() {
  if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then
    echo "Error: $1 requires a non-empty argument." >&2
    usage
  fi
}

docker_tag_value() {
  local value="$1"
  value="${value//[^a-zA-Z0-9_.-]/-}"
  while [[ "$value" == [.-]* ]]; do
    value="${value:1}"
  done
  echo "$value"
}

# Prints the suffix of the image tags for a channel: <version>-<suffix>
channel_tag_suffix() {
  if [[ "$1" == stable ]]; then
    echo "ubuntu-$DISTRO"
  else
    echo "$1-ubuntu-$DISTRO"
  fi
}

# Prints the moving tags this build may update: 'stable' only for final
# releases, 'latest' for final releases and release candidates.
floating_tags() {
  if [[ "$DISTRO" != "$FLOATING_TAG_DISTRO" ]]; then
    return
  fi

  case "$CHANNEL" in
    stable)
      if [[ "$LEILFS_VERSION" != *"~"* ]]; then
        echo "stable"
      fi
      echo "latest"
      ;;
    staging)
      echo "latest"
      ;;
  esac
}

# Prints the LeilFS version a published image was built from, or nothing
# when the tag does not exist or predates the version label. Fails when
# the registry cannot be queried, so tags never move on a guess.
published_version() {
  local output

  if output="$(docker buildx imagetools inspect "$1" \
    --format "{{ index .Image.Config.Labels \"$VERSION_LABEL\" }}" 2>&1)"; then
    echo "$output"
  elif [[ "$output" != *": not found"* ]]; then
    echo "Error: cannot read the LeilFS version of $1: $output" >&2
    return 1
  fi
}

push_floating_tag() {
  local image="$1"
  local remote_image="$2"
  local base_image="$3"
  local current_version

  current_version="$(published_version "$remote_image")" || exit 1
  if [[ -n "$current_version" ]] &&
    ! docker run --rm "$base_image" dpkg --compare-versions "$LEILFS_VERSION" ge "$current_version"; then
    echo "Keeping $remote_image: it points to newer LeilFS version $current_version."
    return
  fi

  echo "Tagging $image as $remote_image (was: ${current_version:-unset})"
  docker tag "$image" "$remote_image"
  echo "Pushing $remote_image"
  docker push "$remote_image"
}

# Default Docker Hub user/org
HUB_USER="leilfs"
CHANNEL="stable"
SMOKE_TEST=false
BUILD=true
PUSH=true

# Moving tags carry no distro, so only one distro may update them
FLOATING_TAG_DISTRO="24.04"
VERSION_LABEL="io.leil.leilfs.version"

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --leilfs-version)
      require_value "$@"
      LEILFS_VERSION="$2"
      shift 2
      ;;
    --distro)
      require_value "$@"
      DISTRO="$2"
      shift 2
      ;;
    --hub-user)
      require_value "$@"
      HUB_USER="$2"
      shift 2
      ;;
    --channel)
      require_value "$@"
      CHANNEL="$2"
      shift 2
      ;;
    --smoke-test)
      SMOKE_TEST=true
      shift
      ;;
    --no-push)
      PUSH=false
      shift
      ;;
    --push-only)
      BUILD=false
      shift
      ;;
    --image-tag)
      require_value "$@"
      IMAGE_TAG="$2"
      shift 2
      ;;
    *)
      usage
      ;;
  esac
done

if [[ -z "$LEILFS_VERSION" || -z "$DISTRO" ]]; then
  usage
fi

if [[ "$BUILD" != true && ( "$PUSH" != true || "$SMOKE_TEST" == true ) ]]; then
  echo "Error: --push-only cannot be combined with --no-push or --smoke-test." >&2
  usage
fi

DOCKER_LEILFS_VERSION="$(docker_tag_value "$LEILFS_VERSION")"
if [[ -z "$DOCKER_LEILFS_VERSION" ]]; then
  echo "Error: --leilfs-version does not contain any Docker tag compatible characters." >&2
  usage
fi

if [[ "$DOCKER_LEILFS_VERSION" != "$LEILFS_VERSION" ]]; then
  echo "Using LeilFS package version '$LEILFS_VERSION' and Docker tag version '$DOCKER_LEILFS_VERSION'."
fi

if [[ -n "$IMAGE_TAG" ]]; then
  DOCKER_IMAGE_TAG="$(docker_tag_value "$IMAGE_TAG")"
  if [[ -z "$DOCKER_IMAGE_TAG" ]]; then
    echo "Error: --image-tag does not contain any Docker tag compatible characters." >&2
    usage
  fi
  if [[ "$DOCKER_IMAGE_TAG" != "$IMAGE_TAG" ]]; then
    echo "Using published image tag '$DOCKER_IMAGE_TAG' (sanitized from '$IMAGE_TAG')."
  fi
fi

CHANNEL="$(echo "$CHANNEL" | xargs)"
if [[ "$CHANNEL" != "stable" && "$CHANNEL" != "staging" && "$CHANNEL" != "experimental" ]]; then
  echo "Error: --channel must be one of: stable, staging, experimental." >&2
  usage
fi

# Every tag ends in the channel and distro suffix, so the whole tag is
# checked against Docker's 128-character limit before anything is built.
TAG_SUFFIX="$(channel_tag_suffix "$CHANNEL")"
for tag_version in "$DOCKER_LEILFS_VERSION" "$DOCKER_IMAGE_TAG"; do
  if [[ -n "$tag_version" && ${#tag_version} -gt $((127 - ${#TAG_SUFFIX})) ]]; then
    echo "Error: the Docker tag for '$tag_version' would exceed 128 characters with its channel and distro suffix." >&2
    usage
  fi
done

# Docker Hub login if credentials are present
if [[ "$PUSH" == true && -n "$DOCKER_USER" && -n "$DOCKER_PASS" ]]; then
  printf "%s\n" "$DOCKER_PASS" | docker login -u "$DOCKER_USER" --password-stdin
fi

build_channel() {
  local channel="$1"
  local tag_suffix
  tag_suffix="$(channel_tag_suffix "$channel")"
  local base_image
  local leilfs_repository

  case "$channel" in
    stable)
      base_image="leil-base:ubuntu-$DISTRO"
      leilfs_repository="saunafs-ubuntu-$DISTRO"
      ;;
    staging)
      base_image="leil-base:staging-ubuntu-$DISTRO"
      leilfs_repository="saunafs-ubuntu-$DISTRO-staging"
      ;;
    experimental)
      base_image="leil-base:experimental-ubuntu-$DISTRO"
      leilfs_repository="saunafs-ubuntu-$DISTRO-experimental"
      ;;
    *)
      echo "Error: unsupported channel '$channel'. Supported channels: stable, staging, experimental." >&2
      exit 1
      ;;
  esac

  if [[ "$BUILD" == true ]]; then
    # 1. Build base image

    echo "Building $channel base image: $base_image"
    docker build \
      -t "$base_image" \
      --build-arg BASE_IMAGE="ubuntu:$DISTRO" \
      --build-arg LEILFS_REPOSITORY="$leilfs_repository" \
      ./leil-base

    # 2. Build and tag all component images

    echo "Building $channel component images with LeilFS version $LEILFS_VERSION and distro $DISTRO"
    LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" docker compose build --build-arg LEILFS_VERSION="$LEILFS_VERSION"
    # All uRaft nodes share one image, so building a single node is enough
    LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" docker compose -f docker-compose.uraft.yml build --build-arg LEILFS_VERSION="$LEILFS_VERSION" uraft1

    if [[ "$SMOKE_TEST" == true ]]; then
      echo "Running the smoke test against the $channel images"
      LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" ci/smoke-test.sh
      LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" docker compose down
      echo "Running the uRaft test against the $channel images"
      LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" ci/uraft-test.sh
      LEILFS_VERSION="$DOCKER_LEILFS_VERSION" TAG_SUFFIX="$tag_suffix" BASE_IMAGE="$base_image" docker compose -f docker-compose.uraft.yml down
    fi
  else
    # Never rebuild here: only push the images that were built and tested
    echo "Pushing the $channel images built by a previous run (--push-only)"
    for component in master metalogger cgiserver chunkserver client uraft nfs-ganesha; do
      if ! docker image inspect "leil-$component:$DOCKER_LEILFS_VERSION-$tag_suffix" >/dev/null 2>&1; then
        echo "Error: leil-$component:$DOCKER_LEILFS_VERSION-$tag_suffix has not been built." >&2
        exit 1
      fi
    done
  fi

  if [[ "$PUSH" != true ]]; then
    echo "Skipping the push (--no-push)."
    return
  fi

  # 3. Push all images to Docker Hub
  # --image-tag replaces only the version part: tags keep the
  # <version>-<channel>-ubuntu-<distro> form of the other published images
  local publish_tag="${DOCKER_IMAGE_TAG:-$DOCKER_LEILFS_VERSION}-$tag_suffix"
  for component in master metalogger cgiserver chunkserver client uraft nfs-ganesha; do
    IMAGE="leil-$component:$DOCKER_LEILFS_VERSION-$tag_suffix"
    REMOTE_IMAGE="$HUB_USER/leil-$component:$publish_tag"
    echo "Tagging $IMAGE as $REMOTE_IMAGE"
    docker tag "$IMAGE" "$REMOTE_IMAGE"
    echo "Pushing $REMOTE_IMAGE"
    docker push "$REMOTE_IMAGE"

    for floating_tag in $(floating_tags); do
      push_floating_tag "$IMAGE" "$HUB_USER/leil-$component:$floating_tag" "$base_image"
    done
  done
}

build_channel "$CHANNEL"

echo "Done."
