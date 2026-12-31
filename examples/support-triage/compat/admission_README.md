# Support ticket admission candidate probe

A support API must stop taking new tickets during deployment without discarding requests it already admitted. A client uploading a partial body must not consume a slot intended for ticket execution.

Install [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28), Clang 16+, Git, and `lsof`. Run from this directory:

```sh
(
  set -e
  work=$(mktemp -d)
  trap 'rm -r "$work"' EXIT
  blood pkg fetch
  blood --frozen build triage_admission.main -o "$work/listener"
  blood --frozen run triage_admission_check.main -- "$work/listener"
)
```

The probe prints separate `PASS` lines for slot ownership and drain. The [combined compatibility replay](README.md) runs the same check on the verified candidate archive.

The loopback listener uses the same derived ticket operation as the [native control](typed_README.md). It checks a stop flag in `Exchange.check_head`; a successful head check is the admission point. It acquires the execution slot only in the synchronous completed-body `Exchange.handle` and releases it when the function returns, before the reactor writes the response. The native control remains unchanged.

The probe holds a partial request open while a complete ticket succeeds, waits for the interrupted socket to close, then checks that invalid completed input returns `422` without blocking the next ticket. During drain, an already accepted socket that has not sent its head receives `503` and EOF. A request whose head was approved before drain can still finish; its ticket counter shows the late request never entered the service.

This proves the synchronous ownership seam on this fixture. It does not bound transport buffers, qualify worker concurrency or response flushing, or require cleanup after a process trap. The tenant header is a local test control, not authentication. See the [toolchain evidence](../../../docs/compatibility/blood-toolchain.md) for the remaining production requirements.
