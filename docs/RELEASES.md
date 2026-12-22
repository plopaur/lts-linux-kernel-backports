# CI and releases

`.github/workflows/build.yml` builds the variants needed by all distros (or,
in a manual run, only by those given in `distros`), one job per variant, in
parallel on GitHub-hosted runners. It runs the [tests](TESTING.md) and
uploads the packages as workflow artifacts (kept 30 days). Each job ends with
a short report in the run summary: build time, peak disk use and package size.
A build takes about 1.5-2 hours per variant; GitHub-hosted jobs are limited to
6 hours each, and builds are free for public repositories.

The jobs run on `ubuntu-26.04`, not `ubuntu-latest`: the runner image decides
the compiler and with it the CPU level and the gcc needed for external modules
(see [CPU level](BUILDING.md#cpu-level)), so a new image is a deliberate change. Actions
are pinned to commit SHAs; Dependabot proposes updates monthly.

Every job of every workflow starts with `.github/runner-info.sh`, which logs
where it runs: cloud, region and instance type (from the metadata service or
the image's apt mirror; GitHub's runners run on AWS and Azure), public and
local IP addresses, CPU model, cores and GHz, memory, free disk space, KVM,
runner name and image version, and adds one row to the run summary. It is
there to analyse failures that may depend on the runner, such as the
`HTTP 403` when publishing a release.

## Releases

The workflow runs every hour from 05:44 to 20:44 UTC. kernel.org publishes
stable releases between about 04:00 and 19:00 UTC, so a new one is built
within about an hour. GitHub does not guarantee scheduled runs: it starts some
late or skips them, so it can take longer; a manual run builds at once. Each
scheduled run looks up the latest point release of the series in `SERIES`
(currently only 6.12) and checks whether a GitHub Release of it exists, in any
revision (`v6.12.121-1`, `v6.12.121-2`, ...). If one does, nothing is built
and the run ends after a few seconds. If not, it builds revision 1 for every
distro and, when all builds and tests pass, publishes a release with every
package, the kernel source tarball and its signature, a `SHA256SUMS` file and a
signed build provenance attestation for each of these files. The release notes
(written by `.github/release-notes.sh`) contain the install commands for each
variant and, if there are any, the subjects of this repository's commits since
the previous release. If a build fails, no release is made and the next
scheduled run tries again.

Manual runs always build; they only publish a release with `-f release=true`.
To re-release a version (e.g. after a config change), raise the revision.

```sh
gh workflow run build.yml                                   # latest 6.12.x, all distros (four variants)
gh workflow run build.yml -f version=6.12.120
gh workflow run build.yml -f distros="centos-7 centos-stream-9"  # only these targets (builds el only)
gh workflow run build.yml -f release=true                   # build and publish a release
gh workflow run build.yml -f release=true -f revision=2     # re-release the same version
gh workflow run build.yml -f extra=binder -f distros=debian-bullseye-11  # an extra, no release
gh workflow disable build.yml                               # turn it off (enable: turn it on)
```
