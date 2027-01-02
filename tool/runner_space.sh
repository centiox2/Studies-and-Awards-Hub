#!/usr/bin/env bash
# Makes room for an Android build on GitHub's own build machine. Those for a
# private repository have about half the disk and memory of those for a public
# one, and the build ran out of both. Only ever on such a machine: it removes
# tools that came with it and that the app doesn't use.
set -euo pipefail
if [ "${GITHUB_ACTIONS:-}" != true ] || [ "${RUNNER_ENVIRONMENT:-}" != github-hosted ]; then
  echo "Only for GitHub's build machines."
  exit 1
fi
df -h / | tail -1
sudo rm -rf /usr/share/dotnet /usr/share/swift /opt/ghc /usr/local/.ghcup \
  /opt/hostedtoolcache/CodeQL /usr/local/share/powershell /usr/local/share/boost
# The app's NDK is downloaded by the build when it isn't there; keep only that
# generation (28) of the ones that came along.
for ndk in "${ANDROID_HOME:-/usr/local/lib/android/sdk}"/ndk/*; do
  case "${ndk##*/}" in 28.*) ;; *) sudo rm -rf "$ndk" ;; esac
done
df -h / | tail -1
# Goes before android/gradle.properties, which allows more than all there is.
mkdir -p ~/.gradle
echo 'org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=512m' >> ~/.gradle/gradle.properties
free -h | sed -n 2p
