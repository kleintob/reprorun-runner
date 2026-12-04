# reprorun-runner

Draft runner of ReproRun (ReproHub, work package 2) for SURF's Blind SANE and
other places that run one container without network.

A researcher hands in an RO-Crate that follows [PROFILE.md](PROFILE.md) (draft
v0.1, to be agreed with others). The data provider puts it, with the data, where
the container sees it as `/input`. The runner checks every file against its hash,
refuses anything not listed, takes the datasets by name from the provider, runs the
declared command and writes a result crate with an unsigned manifest to `/output`.
Signing follows the data provider's output check, outside the run.

This image is also the environment (R 4.5.1, data.table, fixest): a crate names
it and cannot bring its own.

Exit codes: 0 ran; 1 command failed or outputs missing; 2 crate refused.
