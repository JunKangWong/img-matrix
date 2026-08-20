# img-matrix

Compare the container images declared across two Kubernetes clusters, side by side.

Staging and production drift. A service gets a hotfix in one cluster and the
change never lands in the other, and you find out weeks later when the bug comes
back. `kubectl get deploy -A -o wide` on two terminals doesn't help — you end up
eyeballing two long lists that aren't in the same order.

This prints one table, sorted, aligned, with the rows that differ marked in red.

## Usage

```
img-matrix.sh [-t] [-d] [-l] [-C] <kubeconfig-a> <kubeconfig-b>
```

| flag | effect |
| --- | --- |
| `-t` | compare tags only — strip registry and image name |
| `-d` | show drifted rows only |
| `-l` | shade for a light terminal background |
| `-C` | no colour, no shading |

Exits `0` when the two clusters match and `1` when anything drifts, so it works
as a CI gate.

## Example

```
$ img-matrix.sh -t ~/.kube/staging.yaml ~/.kube/prod.yaml

┌────────────────────────┬─────────┬────────┬───┐
│ WORKLOAD               │ staging │ prod   │   │
├────────────────────────┼─────────┼────────┼───┤
│ core/api-gateway       │ 2.4.1   │ 2.4.1  │   │
│ core/billing-worker    │ 1.9.0   │ 1.8.3  │ ◆ │
│ core/scheduler         │ 0.6.2   │ 0.6.2  │   │
│ edge/rate-limiter      │ 3.1.0   │ (absent)│ ◆ │
└────────────────────────┴─────────┴────────┴───┘
4 workloads   2 match   2 drift   1 absent on one side
```

## How it works

`kubectl get deploy,sts,ds -A` with a jsonpath template pulls
`namespace/name` and the image list for every container. `sed` strips registry
hostnames so `myreg.azurecr.io/billing:1.9.0` and `billing:1.9.0` compare equal.
`awk` dedupes repeated containers within a workload — sidecars injected into
every pod would otherwise dominate the column width.

Both sides get sorted under `LC_ALL=C` and merged with `join -a1 -a2`, so a
workload present in only one cluster still appears, with `(absent)` on the other
side.

Rendering is a second `awk` pass. It measures every column before printing, then
uses foreground-only escape resets so the alternating row background survives
across a coloured cell.

## Limitations

It reads what the spec **declares**, not what's actually running. Mid-rollout,
pods may still be on the old image while the spec already names the new one.

It covers Deployments, StatefulSets and DaemonSets. Not CronJobs, Jobs, or bare
Pods.

Digest-pinned images (`image@sha256:...`) compare as opaque strings, so `-t`
won't give you anything readable for them.

## Requirements

`kubectl`, plus the `awk`, `sed`, `join` and `sort` that ship with any Linux or
macOS box. No Go, no Python, no cluster-side install.

Read-only. It never writes to either cluster.