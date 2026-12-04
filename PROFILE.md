# ReproRun run profile, draft v0.1

Status: **draft for discussion**, 4 December 2026. Not agreed with anyone. Meant as a
concrete, running example to bring to the RO-Crate profile work of 4TU.ResearchData,
SURF and the Netherlands eScience Center, not as a convention of our own. Every
`reprorun:` term below is a placeholder for a term to be agreed there.

Profile identifier (placeholder):
`https://github.com/kleintob/reprorun-runner/blob/main/PROFILE.md#v0.1`

## Purpose

A crate that follows this profile says **completely** how to run an analysis without
a network: which environment, which command, which files (with hashes), which
dataset (by name and hash, not by path) and which outputs to expect. A runner
operated by somebody else (e.g. a data provider in a trusted research environment)
can then run it without asking the author anything, and refuse it if anything does
not match.

## Requirements

An RO-Crate 1.1 metadata file `ro-crate-metadata.json`, plus:

1. **Root** (`./`): `conformsTo` includes the profile identifier above.
   `mainEntity` points to the run specification.
2. **Every file** in the crate is a `File` entity with a relative `@id` and
   `reprorun:sha256` (lower-case hex). The crate contains no other files. A file
   that is missing, has a different hash, or is present but not listed makes the
   runner refuse the crate.
3. **Run specification** (the `mainEntity`, a `File` that is also a
   `SoftwareSourceCode`) carries:
   - `reprorun:environment`: identifier of an environment the runner provides,
     e.g. `reprorun/r-4.5.1-fixest@0.1`. The crate cannot bring its own image; the
     runner offers fixed, pinned templates (R now, Python later).
   - `reprorun:command`: the command as a JSON array, run from the crate root.
   - `reprorun:outputs`: paths (relative to the crate root) of the files that are
     the result. Only these leave the run.
4. **Datasets** the crate does not contain: a `Dataset` entity (not the root) with
   `name` (file name as the data provider holds it), `reprorun:sha256` of the
   uncompressed bytes, `reprorun:placeAt` (relative path where the command expects
   it), and optionally `identifier` (e.g. a DOI). The runner looks the name up in the
   data provider's area, checks the hash and places a copy; the crate never gives a
   path into the provider's storage.

## What the runner returns

An output folder that is itself an RO-Crate (Workflow Run Crate style): the output
files, a `CreateAction` linking the submitted crate (by the hash of its metadata
file), the datasets read, the environment and the results with their hashes, and a
flat `runner-manifest.json` with a `run_digest` over all of it. Signing is not part
of the run: it happens after the data provider's output check, where the analysis
cannot reach the key.

## Open, to agree with 4TU / SURF / eScience

- Standard terms instead of `reprorun:` (hashes, command, environment, placement).
- Relation to Workflow Run Crate, Process Run Crate and Five Safes RO-Crate.
- Salted hashes for confidential datasets (a plain hash confirms a guess).
- Environment identifiers: by image digest, by Nix/Guix derivation, or by template
  name; what "complete" requires (cf. the question whether a result is reproducible
  if the image itself is not).
- Levels of completeness; hierarchical profiles.
