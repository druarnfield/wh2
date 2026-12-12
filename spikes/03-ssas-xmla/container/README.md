# ssas-test container

One image with everything needed to test SSAS access from Linux: DuckDB v2.0.1, the `xmla` extension built from source, and the NTLM and Kerberos libraries. Nothing is installed on the host apart from Docker.

Image: `ghcr.io/druarnfield/wh2-ssas-test:latest`

## Quick start

```bash
docker pull ghcr.io/druarnfield/wh2-ssas-test:latest

# 1. No server needed: confirm the image works and NTLM is installed.
docker run --rm ghcr.io/druarnfield/wh2-ssas-test info

# 2. Settings. Copy the template and fill in host, user and database.
cp ssas.env.example ssas.env

# 3. Can we reach the server and log in? You are prompted for the password.
docker run --rm -it --env-file ssas.env ghcr.io/druarnfield/wh2-ssas-test check

# 4. Run your own queries. Put .mdx or .dax files in ./queries; results land in ./out.
mkdir -p queries out && chmod 777 out
docker run --rm -it --env-file ssas.env \
  -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test run /queries/my_query.mdx
```

`ssas.env` is four or five lines:

```
SSAS_HOST=ssas-server.example.internal
SSAS_PORT=2383
SSAS_USER=DOMAIN\your.name
SSAS_CATALOG=Your SSAS Database
```

Write the values exactly as they are, with no quotes, even if they contain spaces or a backslash.

## Commands

| Command | What it does |
|---|---|
| `info` | Versions and installed auth mechanisms. Needs no server. |
| `check` | Tests the TCP port, logs in, lists databases, and lists cubes and tables if `SSAS_CATALOG` is set. |
| `run FILE` or `run DIR` | Runs each query file, or every `.mdx` and `.dax` file in a folder. Prints the time taken, row and column counts, column names and types, and the first 20 rows. Saves `<name>.csv` and `<name>.parquet` to `/out` if it is mounted. |
| `discover TYPE` | Runs an XMLA discover request, such as `MDSCHEMA_MEASURES` or `MDSCHEMA_DIMENSIONS`. |
| `sql "STATEMENT"` | Runs any DuckDB SQL with the connection ready. The secret is named `ssas`. |
| `shell` | Interactive DuckDB shell with the connection ready. Needs `-it`. |

## Query files

Each file holds **one** MDX or DAX statement, exactly as you would run it in SSMS or DAX Studio. The statement must start with `SELECT`, `WITH`, `EVALUATE`, `DEFINE`, or `VAR`; the extension refuses anything else. If a file starts with a comment and is refused, remove the comment.

MDX goes to Multidimensional databases and DAX to Tabular ones. `examples/` in the image (`queries/` here) has one of each as a template; they use AdventureWorks names and will not run against your server unchanged.

To run every `.mdx` and `.dax` file in the folder, in name order, pass the folder itself. The command exits non-zero if any query fails:

```bash
docker run --rm -it --env-file ssas.env -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test run /queries
```

## The password

The safest way is to let the command prompt for it: use `-it` and leave `SSAS_PASSWORD` unset. It is not echoed and is not stored.

For unattended runs, put the password alone in a file readable only by you and mount it:

```bash
docker run --rm --env-file ssas.env \
  -v "$HOME/.ssas-password:/run/ssas-password:ro" -e SSAS_PASSWORD_FILE=/run/ssas-password \
  ghcr.io/druarnfield/wh2-ssas-test check
```

Avoid `-e SSAS_PASSWORD=...` on the command line: it lands in shell history and in `docker inspect`.

## Settings

| Variable | Meaning | Default |
|---|---|---|
| `SSAS_HOST` | Server hostname | required |
| `SSAS_PORT` | TCP port. The default instance uses 2383. A named instance uses another port, set in its `msmdsrv.ini`. | 2383 |
| `SSAS_USER` | `DOMAIN\user` or `user@domain` | required for NTLM |
| `SSAS_CATALOG` | SSAS database name | required for `run` |
| `SSAS_MECHANISM` | `ntlm`, `kerberos`, or `negotiate` | `ntlm` |
| `SSAS_SPN` | Service principal name, if the server needs one | unset |
| `SSAS_SHOW_ROWS` | Rows of each result to print | 20 |

## What to bring back

For each query you try: whether it ran, the time, the row count, and the column names and types printed. For anything that failed: the exact error text. The saved CSV lets you compare numbers with the same query run in SSMS.

Things worth noting, because the extension's docs flag them:

- Every column is expected to come back as text (`VARCHAR`), including numbers.
- MDX column names are expected to be MDX unique names, such as `[Date].[Calendar Year].[Calendar Year].[MEMBER_CAPTION]`.
- Kerberos was not verified by the extension's authors against a live server; NTLM was.

## If something fails

| Symptom | Likely cause |
|---|---|
| `check` says the port is CLOSED | Wrong host or port, or a firewall between this machine and the server. The extension uses the native TCP protocol, not HTTP. |
| `no usable credential for the requested mechanism` | NTLM is not registered in the image (run `info`), or user and password were not supplied. |
| Login fails with NTLM | Try `SSAS_USER` in the other form (`user@domain` instead of `DOMAIN\user`). The server may also only accept Kerberos. |
| Statement refused | The file does not start with one of the allowed keywords, or contains more than one statement. |
| `docker pull` is denied | The image is private. Either make the package public in GitHub (Packages, then Package settings), or `docker login ghcr.io` with a token that has `read:packages`. |

For Kerberos, mount your `krb5.conf` at `/etc/krb5.conf` and set `SSAS_MECHANISM=kerberos`; the user and password are used to get a ticket. This path is untested.

## Without a registry

If the work machine cannot reach `ghcr.io`, carry the image as a file:

```bash
docker save ghcr.io/druarnfield/wh2-ssas-test:latest | gzip > ssas-test.tar.gz   # on a machine that has it
gunzip -c ssas-test.tar.gz | docker load                                          # on the work machine
```

## Building it yourself

```bash
docker build -t ssas-test spikes/03-ssas-xmla/container
```

The build compiles DuckDB's core and the extension, which takes roughly 10 to 15 minutes on 16 cores and longer on fewer. The image is rebuilt and published by `.github/workflows/ssas-test-image.yml` whenever this folder changes.

This build is an unsigned DuckDB extension from an experimental project (`hugr-lab/xmla-extention`, commit `c6112da`). It is read-only by design, but connect with an account that only has read permission.
