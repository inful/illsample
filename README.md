# illsample

[![CI](https://github.com/inful/illsample/actions/workflows/ci.yml/badge.svg)](https://github.com/inful/illsample/actions/workflows/ci.yml)
[![Release](https://github.com/inful/illsample/actions/workflows/release.yml/badge.svg)](https://github.com/inful/illsample/actions/workflows/release.yml)
[![Go Reference](https://pkg.go.dev/badge/github.com/inful/illsample.svg)](https://pkg.go.dev/github.com/inful/illsample)
[![License: GPLv3](https://img.shields.io/badge/License-GPLv3-blue.svg)](./LICENSE)

A Go library and CLI for parsing, writing, and verifying Illumina sample sheets.

Illumina sequencers consume a *sample sheet* — a small CSV-ish file — that tells the
basecaller which samples are in which wells, what indices to expect, and how to
demultiplex the run. The format has had two main versions in the wild: the
[v1 legacy CSV](#v1-legacy-csv) and the [v2 IEM sectioned format](#v2-iem-sections),
both supported by `bcl2fastq`, DRAGEN, and BaseSpace. `illsample` reads both,
writes both, and runs a battery of validation rules so you can catch problems
before they reach the sequencer.

The layouts follow Illumina's own documentation: the *Sequencing Sample Sheet
Format Specifications* (Pub. No. 970-2017-004-A) and the *MiSeq Sample Sheet
Quick Reference Guide* (Part # 15028392), together with the IEM and BCL Convert
dialects.

## Features

- **Parse v1 (legacy CSV) and v2 (IEM sectioned) sample sheets** with the same
  auto-detecting `illsample.Parse` function. Use `illsample.ParseV1` or
  `illsample.ParseV2` to force a specific format.
- **Write** sample sheets back to disk in either format. Round-trips are
  lossless: unknown columns and unknown sections are preserved.
- **Verify** with a layered model. Each finding is an `Issue` tagged with a
  `Severity` (error or warning) and a `Location` (sheet / section / row / column).
  Use `VerifyOptions` to suppress warnings or promote them to errors.
- **CLI** with `validate`, `new`, `convert`, and `info` subcommands for shell pipelines.
- **Container image** (`ghcr.io/inful/illsample`) for running the CLI in CI.
- **Zero external dependencies.** Pure standard library.
- **Fuzzed.** The parser and the writer are exercised by `go test -fuzz`
  to guard against panics on malformed input and against a write that
  loses a sample.

## Installation

### From source

```bash
go install github.com/inful/illsample/cmd/illsample@v0.8.0
```

### From a release

Pre-built binaries for Linux, macOS, Windows, and FreeBSD (amd64,
arm64, 386 where supported) are attached to every
[GitHub release](https://github.com/inful/illsample/releases). Each
archive is named `illsample_<version>_<os>_<arch>.tar.gz` (`zip` on
Windows). Grab the archive for your platform, extract it, and put the
binary on your `PATH`.

```bash
# Example: Linux amd64, release v0.8.0
curl -L -o illsample.tar.gz \
  https://github.com/inful/illsample/releases/download/v0.8.0/illsample_0.8.0_linux_amd64.tar.gz
tar -xzf illsample.tar.gz
sudo mv illsample /usr/local/bin/
```

The archive name carries the version, so take it from the release page
at <https://github.com/inful/illsample/releases/latest>.

Verify the SHA-256 sum against the `*_SHA256SUMS` file in the same
release.

### Docker

The container image wraps the same binary. It is a CLI, not a service:
mount the directory the sheet lives in and point the tool at the file.

```bash
docker pull ghcr.io/inful/illsample:latest
docker run --rm -v "$PWD:/work" ghcr.io/inful/illsample:latest validate /work/SampleSheet.csv
```

Images are published for `linux/amd64` and `linux/arm64` with every
release, tagged with the exact version, the major.minor version, and
`latest`.

### Docker, for a workflow engine

The image above is distroless — no shell, no package manager, the
binary as its `ENTRYPOINT`. That is right for a human, and wrong for a
workflow engine: Nextflow runs a task as

```bash
docker run <image> /bin/bash -ue <task>/.command.sh
```

so the image needs a shell, and an `ENTRYPOINT` swallows that command
and hands it to the binary as arguments. The `-task` variant is the
same static binary on alpine with bash and no `ENTRYPOINT`:

```bash
docker pull ghcr.io/inful/illsample:latest-task
docker run --rm ghcr.io/inful/illsample:latest-task /usr/local/bin/illsample version
```

It runs as root on purpose — a task writes into the work directory the
engine mounts, and that directory belongs to the user who started the
run.

## Quick start

### Library

```go
package main

import (
    "fmt"
    "os"

    "github.com/inful/illsample"
)

func main() {
    f, err := os.Open("SampleSheet.csv")
    if err != nil {
        panic(err)
    }
    defer f.Close()

    sheet, err := illsample.Parse(f)
    if err != nil {
        panic(err)
    }

    result := illsample.Verify(sheet)
    if result.HasErrors() {
        for _, iss := range result.Errors() {
            fmt.Fprintf(os.Stderr, "error %s: %s [%s]\n",
                iss.Code, iss.Message, iss.Location)
        }
        os.Exit(1)
    }
    for _, iss := range result.Warnings() {
        fmt.Fprintf(os.Stderr, "warning %s: %s [%s]\n",
            iss.Code, iss.Message, iss.Location)
    }

    // Re-emit as v2.
    if err := illsample.WriteV2(os.Stdout, sheet); err != nil {
        panic(err)
    }
}
```

### Building a sheet

To create a sheet rather than read one, fill in a `SampleSheet`:

```go
sheet := &illsample.SampleSheet{
    Format: illsample.FormatV2,
    // Header is the [Header] section: the run metadata Illumina's
    // specification puts at the top of every v2 sheet.
    Header: map[string]string{
        "FileFormatVersion": "2",
        "RunName":           "MyRun",
    },
    // Reads is the [Reads] section: the run layout.
    Reads: &illsample.Reads{
        Read1Cycles:  151,
        Read2Cycles:  151,
        Index1Cycles: 8,
        Index2Cycles: 8,
    },
    // Data is the [Data] section: one Sample per row.
    Data: []illsample.Sample{
        {
            SampleID:      "sample_01",
            SampleName:    "sample_one",
            SamplePlate:   "plate1",
            SampleWell:    "A1",
            Index:         "ATCGATCG",
            Index2:        "GCTAGCTA",
            SampleProject: "RNAseq",
        },
    },
}

if err := illsample.Write(os.Stdout, sheet); err != nil {
    panic(err)
}
```

The model in one table:

| Field | What it is |
|-------|------------|
| `Format` | `FormatV1` or `FormatV2`; picks the writer |
| `Header` | the `[Header]` section, as key/value pairs (v2 only) |
| `Columns` | the column names of the data section |
| `Reads` | the `[Reads]` section (v2 only) |
| `Settings` | the `[Settings]` section (v2 only) |
| `Manifests` | the `[Manifests]` section (v2 only) |
| `Data` | the samples, one `Sample` per row |
| `Extra` | sections the model does not name, kept for round-trips |

A `Sample` holds the columns Illumina defines by name (`SampleID`,
`SampleName`, `Index`, `Index2`, `SampleProject`, …); anything else
goes in `Sample.Extra`, keyed by the column name.

A v2 sheet must carry the `[Header]` section — Illumina's
specification says so, and `Verify` fails a sheet without it
(`E_V2_NO_HEADER`). The `[Reads]` section holds the cycle counts,
which some software takes from the run instead of from the sheet, so
its absence is a warning (`W_V2_NO_READS`), not an error.

### CLI

```bash
# Validate a sheet; exit 0 on success, 1 on errors, 2 on usage errors.
# Diagnostics go to stderr; the summary line goes to stdout.
illsample validate SampleSheet.csv

# Strict mode: treat warnings as errors.
illsample validate -strict SampleSheet.csv

# Force the input format instead of auto-detecting it.
illsample validate -f v2 SampleSheet.csv

# Print a summary of the sheet.
illsample info SampleSheet.csv

# Start a sheet to fill in; v2 by default, -f v1 for the legacy layout.
illsample new > Sheet.csv
illsample new -f v1 > Sheet.csv

# Convert v1 to v2.
illsample convert -f v2 SampleSheet.csv > Sheet_v2.csv

# Read from stdin.
cat SampleSheet.csv | illsample validate -
```

## The two formats

### v1 (legacy CSV)

A single CSV with a header row. Column order does not matter; columns are
matched by name. Required columns for `bcl2fastq`:

- `Sample_ID` (or `SampleID`)
- `Sample_Name` (or `SampleName`)
- `index` (and optionally `index2` for dual-indexed runs)
- `Sample_Project` (or `SampleProject`)

A sheet that records no columns gets Illumina's own `bcl2fastq`
template as its header: `Sample_ID,Sample_Name,index,index2,Sample_Project,Description`.

A minimal v1 sheet:

```csv
Sample_ID,Sample_Name,index,Sample_Project
sample_01,sample_one,ATCGATCG,Project_Alpha
sample_02,sample_two,GCTAGCTA,Project_Alpha
```

### v2 (IEM sections)

A sequence of sections, each introduced by a `[Name]` header. The
Illumina Experiment Manager (IEM) emits this layout; `bcl2fastq` and
DRAGEN both accept it. The canonical v2 layout is:

```ini
[Reads]
Read1Cycles,151
Read2Cycles,151
Index1Cycles,8

[Settings]
Adapter,AGATCGGAAGAGCACACGTCTGAACTCCAGTCA
AdapterRead2,AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT

[Data]
Sample_ID,Sample_Name,Sample_Plate,Sample_Well,I7_Index_ID,index,I5_Index_ID,index2,Sample_Project,Description
sample_01,sample_one,plate1,A1,UDI001,ATCGATCG,,,RNAseq,first
```

The specification says that a sample sheet must begin with the
`[Header]` section and end with the `[Data]` section; the writer emits
them in that order.

- `[Data]` is a CSV section with the canonical column order above.
- `[Reads]` holds one `Key,Value` pair per line in the layout every
  sample sheet that Illumina publishes uses (`Read1Cycles,151`). The
  parser also reads one cycle count per line, as the specification
  writes it, and a key with its value on the next line.
- `[Settings]` holds one `Key,Value` pair per line in the layout every
  sample sheet that Illumina publishes uses (`Adapter,AGATCG…`). The
  parser also reads a table with a header row of setting names, and a
  single-column section as a key with its value on the next line.
- `[Manifests]` (optional) holds one `Key,Filename` pair per line in
  Illumina's own layout, and one path per line in the IEM layout.
- Any other section is preserved verbatim in `SampleSheet.Extra` so that
  round-trips are lossless.

Illumina's own v2 dialect (the `SampleSheet_v2_template.csv` that BaseSpace
and BCL Convert use) spells the same sections differently and is read too:

```ini
[Reads]
Read1Cycles,151
Index1Cycles,8

[BCLConvert_Settings]
AdapterRead1,AGATCGGAAGAGCACACGTCTGAACTCCAGTCA

[BCLConvert_Data]
Sample_ID,index,index2
sample_01,ATCGATCG,TTAA
```

- `[BCLConvert_Data]` is the data section and `[BCLConvert_Settings]`
  the settings section; `[Reads]` writes `Key,Value` on one line.
- The writer emits the plain `[Data]`, `[Reads]`, `[Settings]` and
  `[Manifests]` sections, whatever the source looked like: a
  `[BCLConvert_Data]` section is written back as `[Data]`.

## Verification rules

| Code | Severity | What it catches |
|------|----------|-----------------|
| `E_NIL_SHEET`               | error   | `Verify` was called with a nil sheet |
| `E_V1_NO_DATA`              | error   | v1 sheet has no data rows |
| `E_V1_MISSING_SAMPLE_ID`    | error   | `Sample_ID` column missing |
| `E_V1_MISSING_SAMPLE_NAME`  | error   | `Sample_Name` column missing |
| `E_V1_MISSING_INDEX`        | error   | neither `index` nor `index2` present |
| `E_V1_MISSING_SAMPLE_PROJECT` | error | `Sample_Project` column missing |
| `E_V1_EMPTY_SAMPLE_ID`      | error   | a row has an empty `Sample_ID` |
| `E_V1_DUPLICATE_SAMPLE_ID`  | error   | the same `Sample_ID` appears twice |
| `E_V1_INVALID_INDEX`        | error   | index contains characters outside A/C/G/T/N |
| `E_V1_INDEX_LENGTH_MISMATCH`| error   | `index` length varies between rows |
| `E_V1_INVALID_SAMPLE_NAME`  | error   | `Sample_Name` contains characters that bcl2fastq will reject |
| `E_V1_INVALID_SAMPLE_ID`    | error   | `Sample_ID` holds a character outside letters, digits, `-` and `_` |
| `E_V1_LONG_SAMPLE_ID`       | error   | `Sample_ID` is longer than 100 characters |
| `E_V2_NO_DATA`              | error   | `[Data]` section has no rows |
| `E_V2_NO_HEADER`            | error   | `[Header]` section is missing |
| `E_V2_MISSING_SAMPLE_ID`    | error   | `Sample_ID` column missing |
| `E_V2_MISSING_INDEX`        | error   | `index` column missing |
| `E_V2_READ1_MISSING`        | error   | `[Reads]` Read1Cycles not specified |
| `E_V2_EMPTY_SAMPLE_ID`      | error   | a row has an empty `Sample_ID` |
| `E_V2_DUPLICATE_SAMPLE_ID`  | error   | the same `Sample_ID` appears twice |
| `E_V2_INVALID_INDEX`        | error   | index contains characters outside A/C/G/T/N |
| `E_V2_INDEX_LENGTH_MISMATCH`| error   | `index` length varies between rows |
| `E_V2_INDEX_VS_READS`       | error   | `index` length does not match `[Reads]` Index1Cycles |
| `E_V2_INVALID_SAMPLE_NAME`  | error   | `Sample_Name` contains illegal characters |
| `E_V2_INVALID_SAMPLE_ID`    | error   | `Sample_ID` holds a character outside letters, digits, `-` and `_` |
| `E_V2_LONG_SAMPLE_ID`       | error   | `Sample_ID` is longer than 100 characters |
| `W_V1_INCONSISTENT_PLATE_WELL` | warning | some rows have plate/well, others don't |
| `W_V1_LONG_SAMPLE_NAME`     | warning | `Sample_Name` is over 100 characters |
| `W_V1_DUPLICATE_COLUMN`     | warning | a column name appears twice in the header |
| `W_V2_MISSING_SAMPLE_NAME`  | warning | `Sample_Name` column missing (optional in the v2 spec) |
| `W_V2_MISSING_SAMPLE_PROJECT` | warning | `Sample_Project` column missing (optional in the v2 spec) |
| `W_V2_NO_ADAPTER`           | warning | no `Adapter`/`AdapterRead1` sequence in the settings |
| `W_V2_NO_READS`             | warning | `[Reads]` section is missing |
| `W_V2_INCONSISTENT_PLATE_WELL` | warning | some rows have plate/well, others don't |
| `W_V2_INCONSISTENT_INDEX_IDS` | warning | `I7_Index_ID` / `I5_Index_ID` only on some rows |
| `W_V2_LONG_SAMPLE_NAME`     | warning | `Sample_Name` is over 100 characters |
| `W_V2_DUPLICATE_COLUMN`     | warning | a column name appears twice in the header |

`Sample_Name` and `Sample_Project` are required in v1 but optional in v2:
Illumina's v2 spec lists only `Sample_ID` and `index` as required data
columns. Use `-strict` to treat the v2 warnings as errors.

The exact list of rules is defined in
[`internal/verify/rules.go`](internal/verify/rules.go). Adding a rule is
a single struct literal in the `allRules` slice.

## API reference

The full API reference is on [pkg.go.dev](https://pkg.go.dev/github.com/inful/illsample).
The most useful entry points are:

- `illsample.Parse(r)` — auto-detect v1/v2 and parse.
- `illsample.ParseV1(r)` / `illsample.ParseV2(r)` — force a format.
- `illsample.Write(w, sheet)` / `illsample.WriteV1` / `illsample.WriteV2` — emit a sheet.
- `illsample.Verify(sheet)` / `illsample.VerifyWithOptions(sheet, opts)` — run rules.

The data model is documented in
[`internal/model/model.go`](internal/model/model.go). The two most
useful types are `SampleSheet` (a parsed sheet) and `Sample` (a single
data row); [Building a sheet](#building-a-sheet) shows how to fill one
in.

## Quirks the parser handles

The v1 and v2 specs are loose, and real-world sheets bend them in
various ways. `illsample` is designed to parse what people actually
send it, not just what the spec says:

- **UTF-8 BOM** at the start of the file is stripped.
- **CRLF or LF** line endings both work.
- **Section names** are case-insensitive (`[Data]`, `[data]`, `[DATA]` are
  equivalent).
- **A text preamble** before the first `[Section]` header is skipped, so a
  sheet that starts with a note is still recognised as v2.
- **Comment lines** starting with `#` (or `//`) are ignored everywhere
  in v2 sheets.
- **Empty `[Settings]`** and empty `[Manifests]` sections are treated
  as "no settings / no manifests" rather than as errors.
- **A line that holds nothing but commas and whitespace** is ignored,
  as the specification asks; it does not become a sample row.
- **A section label may be padded with commas** (`[Header],,,,,,`), and
  so may the records below it (`RunName,MyRun,,,`).
- **The instruction lines of Illumina's v2 template** (the ones in
  angle brackets) are skipped, so the template parses as it is. They
  are not part of the format — Illumina's own template says *"Delete
  all angle brackets (< >) and their contents before uploading"* — and
  a line whose content is a single bracketed word is a value, not an
  instruction.
- **Column names** are case-insensitive, and surrounding whitespace is
  trimmed, so `" Notes"` and `Notes` are the same column. The
  identifier column may be spelled `Sample_ID` or `SampleID`, as
  Illumina's and MiSeq's documents spell it.
- **Unknown sections** are preserved verbatim in `sheet.Extra`, so a
  v2 sheet that contains DRAGEN-specific sections round-trips
  losslessly.
- **Unknown columns** in `[Data]` are preserved per-row in
  `sample.Extra`.
- **Ragged rows** (rows shorter than the header) are tolerated; the
  trailing fields are simply empty.

## Development

```bash
# Run all tests.
go test -race ./...

# Run a quick fuzz pass.
go test -fuzz=FuzzParse -fuzztime=10s ./internal/parser/
go test -fuzz=FuzzWrite -fuzztime=10s ./internal/writer/
go test -fuzz=FuzzVerify -fuzztime=10s ./internal/verify/

# Check coverage.
go test -coverprofile=coverage.out ./...
go tool cover -html=coverage.out
```

## License

GNU General Public License v3.0 or later. See [LICENSE](LICENSE).
