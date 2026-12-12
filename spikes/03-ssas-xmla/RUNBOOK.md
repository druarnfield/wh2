# Runbook: query SSAS from DuckDB on Linux

> **Easier route:** the `container/` folder next to this file packages everything below into one Docker image (`ghcr.io/druarnfield/wh2-ssas-test`) with a command that runs your own MDX or DAX files. See `container/README.md`. Use this runbook only if Docker is not available on the work machine.

**Purpose.** Find out whether DuckDB on Linux can read SQL Server Analysis Services using the `xmla` extension. Takes about 30 to 45 minutes.

**You need:**
- A Linux x86_64 machine on the work network, with `curl`, `tar`, and permission to install packages.
- The file `xmla.duckdb_extension` (46 MB), built on the dev machine. See step 3.
- The SSAS server's hostname and TCP port. The default instance listens on 2383. A named instance uses a different port, set in its `msmdsrv.ini`; ask the SSAS admin. The extension has no instance lookup, so the port is required.
- A Windows domain account with read access to at least one SSAS database.
- To know whether each test database is Tabular or Multidimensional.

**Background.** The extension speaks the native XMLA protocol over TCP. It does not use HTTP, IIS, or `msmdpump.dll`. Its docs are at https://hugr-lab.github.io/xmla-extention/ and the source is https://github.com/hugr-lab/xmla-extention. As of 2026-12-12:

- It is **not published** in DuckDB's community repository for any DuckDB version, so `INSTALL xmla FROM community` fails with HTTP 404. The authors' notes say the repository's build cannot currently produce a version with working NTLM. It has to be built from source and loaded as an unsigned extension.
- Its docs say NTLM was verified against SQL Server 2022, and Kerberos was not verified against a live server.
- Every column comes back as text, and filters are not pushed down.

**What was already checked on the dev machine (2026-12-12).** The extension built cleanly against DuckDB v2.0.1 and loads into the official v2.0.1 binary. `xmla_discover`, `xmla_execute`, and `CREATE SECRET (TYPE xmla ...)` are all present. No SSAS server was available, so nothing past that is tested.

Use **one bash terminal** for the whole runbook: later steps reuse variables set in earlier ones, and the prompts use bash syntax. Keep a text file open and paste in the output of each step. The form at the end summarises it.

## 1. Check the port is reachable

```bash
SSAS_HOST=your-ssas-hostname
SSAS_PORT=2383
timeout 5 bash -c "</dev/tcp/$SSAS_HOST/$SSAS_PORT" && echo "port open" || echo "port closed or filtered"
```

If the port is closed, stop here. Record it and ask the network or SSAS admin about a firewall rule.

## 2. Install DuckDB v2.0.1

The extension loads only into the exact DuckDB version it was built against, so the version matters.

```bash
mkdir -p ~/ssas-spike && cd ~/ssas-spike
curl -fsSL https://install.duckdb.org/v2.0.1/duckdb-cli-linux-amd64.tar.gz -o duckdb-cli.tar.gz
echo "b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca  duckdb-cli.tar.gz" | sha256sum -c -
tar -xzf duckdb-cli.tar.gz && rm duckdb-cli.tar.gz
./duckdb --version
```

Expected: `duckdb-cli.tar.gz: OK` and a version starting `v2.0.1`. If the checksum fails, do not run the binary.

## 3. Get the extension file

**Option A: copy it from the dev machine.** The file is `bin/xmla.duckdb_extension` in the project folder there. Copy it into `~/ssas-spike/` and check it arrived intact:

```bash
echo "227c9c6f2bc23b347f89219387958b6dbd8d1378fe876d0f9b566e264c597946  xmla.duckdb_extension" | sha256sum -c -
```

That build needs glibc 2.25 or newer, so it runs on RHEL 8+, Ubuntu 18.04+, and Debian 10+.

**Option B: build it on the work machine.** Needs Docker, `git`, about 5 GB of disk, and 15 to 20 minutes on a 16-core machine.

```bash
cd ~/ssas-spike
git clone https://github.com/hugr-lab/xmla-extention.git
cd xmla-extention
git checkout -q c6112da   # the commit the dev-machine build used
git submodule update --init --depth 1
git -C duckdb fetch --depth 1 origin tag v2.0.1
git -C duckdb checkout -q v2.0.1

cat > Dockerfile.build <<'EOF'
FROM quay.io/pypa/manylinux_2_28_x86_64
RUN dnf install -y krb5-devel pkgconf-pkg-config git make cmake && dnf clean all
ENV HOME=/tmp
RUN git config --system --add safe.directory '*'
WORKDIR /src
EOF
docker build -t xmla-build -f Dockerfile.build .
docker run --rm -u "$(id -u):$(id -g)" -v "$PWD:/src:z" \
  -e OVERRIDE_GIT_DESCRIBE=v2.0.1 -e CMAKE_BUILD_PARALLEL_LEVEL="$(nproc)" \
  xmla-build make release
cp build/release/extension/xmla/xmla.duckdb_extension ~/ssas-spike/
cd ~/ssas-spike
```

The `git checkout v2.0.1` step matters: the source pins a slightly different DuckDB commit, and an extension built against that will not load into the released v2.0.1 binary.

## 4. Install the authentication libraries

Debian or Ubuntu:

```bash
sudo apt-get update && sudo apt-get install -y libgssapi-krb5-2 libkrb5-3 gss-ntlmssp krb5-user
```

RHEL or Fedora:

```bash
sudo dnf install -y krb5-libs krb5-workstation gssntlmssp
```

The extension links the system Kerberos libraries, and NTLM comes from the separate `gss-ntlmssp` plugin. The package names above are the usual ones; the extension's docs do not list them.

## 5. Load the extension

```bash
./duckdb -unsigned -c "LOAD './xmla.duckdb_extension'; SELECT extension_name, extension_version FROM duckdb_extensions() WHERE extension_name = 'xmla';"
```

Expected: one row, `xmla`, `0.0.1`.

`-unsigned` is required on every run, because this build is not signed by DuckDB. Without it the load fails with "signature is either missing or invalid".

If the load fails with a missing library (`libgssapi_krb5.so.2` or similar), step 4 did not complete; record the message.

## 6. Connect with NTLM

The password is read without echo and passed to DuckDB through a pipe, so it does not land in shell history or a file.

Run each of the next two commands **on its own** and answer its prompt before pasting anything else. Pasting them together can feed the second line to the first prompt.

```bash
IFS= read -r -p "Domain user (DOMAIN\\user or user@domain): " SSAS_USER
```

```bash
IFS= read -r -s -p "Password: " SSAS_PASS; echo
```

Then define the helper and test the connection:

```bash
q() { printf '%s' "$1" | sed "s/'/''/g"; }
ssas() {
  ./duckdb -unsigned -init <(cat <<SQL
LOAD './xmla.duckdb_extension';
CREATE SECRET ssas (TYPE xmla, HOST '$(q "$SSAS_HOST")', PORT $SSAS_PORT,
  MECHANISM 'ntlm', USER '$(q "$SSAS_USER")', PASSWORD '$(q "$SSAS_PASS")');
SQL
) "$@"
}

ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'DBSCHEMA_CATALOGS');"
```

Expected: one row per SSAS database you can see. Record how many rows and the column names.

Pick one of those databases for the remaining steps:

```bash
SSAS_CATALOG="name of one SSAS database from the list above"
```

Known errors:
- `xmla: no usable credential for the requested mechanism` means the NTLM plugin is not installed or not registered. This is what the dev machine reports without `gss-ntlmssp`. Recheck step 4, and confirm a file mentioning `ntlmssp` exists under `/etc/gss/mech.d/`.
- If the secret is refused because of `HOST` or `PORT`, leave them out of the secret and put them in the connection string instead: `'host=<host> port=<port> secret=ssas'`.

If authentication fails for another reason, record the exact error, then try Kerberos (step 6b). If both fail, stop and fill in the form.

### 6b. Kerberos, only if NTLM failed

```bash
kinit your-user@YOUR.REALM
klist
./duckdb -unsigned -c "LOAD './xmla.duckdb_extension'; SELECT * FROM xmla_discover('host=$SSAS_HOST port=$SSAS_PORT mechanism=kerberos', 'DBSCHEMA_CATALOGS');"
```

If this works and NTLM did not, use the connection string `'host=... port=... mechanism=kerberos'` wherever `'secret=ssas'` appears in the remaining steps, and run them with `./duckdb -unsigned -cmd "LOAD './xmla.duckdb_extension'"` in place of `ssas`.

## 7. Discover what is in a database

```bash
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_CUBES', catalog := '$SSAS_CATALOG');"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_MEASURES', catalog := '$SSAS_CATALOG') LIMIT 20;"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_DIMENSIONS', catalog := '$SSAS_CATALOG') LIMIT 20;"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'DBSCHEMA_TABLES', catalog := '$SSAS_CATALOG') LIMIT 20;"
```

Record: does each return rows? Pick one table name (Tabular) or cube name (Multidimensional) and one measure name for the next steps.

## 8. Run a DAX query (Tabular databases)

Replace `Sales` with a real table name from step 7.

```bash
ssas -c ".timer on" -c "SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE TOPN(10, Sales)', catalog := '$SSAS_CATALOG');"
ssas -c ".timer on" -c "CREATE TABLE t AS SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE Sales', catalog := '$SSAS_CATALOG'); SELECT count(*) FROM t; DESCRIBE t;"
```

The second command pulls a whole table from the server, so choose a table of modest size. Record: the row count, the run time for the full-table query, and the column names and types that `DESCRIBE` shows.

Then one aggregate, replacing the column and measure names:

```bash
ssas -c "SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE SUMMARIZECOLUMNS(''Date''[Year], \"Total\", [Your Measure])', catalog := '$SSAS_CATALOG');"
```

## 9. Run an MDX query (Multidimensional databases)

Replace the cube, measure, and hierarchy names.

```bash
ssas -c ".timer on" -c "SELECT * FROM xmla_execute('secret=ssas', 'SELECT {[Measures].[Your Measure]} ON COLUMNS, [Date].[Calendar Year].MEMBERS ON ROWS FROM [Your Cube]', catalog := '$SSAS_CATALOG');"
```

Record: whether rows come back, and what the column names look like. The docs say MDX columns keep MDX unique names such as `[Date].[Calendar Year].[Calendar Year].[MEMBER_CAPTION]`.

## 10. Attach as a database (Tabular only)

```bash
ssas -c "ATTACH 'secret=ssas' AS aw (TYPE xmla); SHOW ALL TABLES;"
```

Then, with a real table name from the output:

```bash
ssas -c "ATTACH 'secret=ssas' AS aw (TYPE xmla); SELECT * FROM aw.\"$SSAS_CATALOG\".\"Sales\" LIMIT 5;"
```

If the `ATTACH` syntax is refused, see https://hugr-lab.github.io/xmla-extention/connecting/ and record what worked.

## 11. Save a result to Parquet

This checks the path the tool would use to land SSAS data elsewhere.

```bash
ssas -c "COPY (SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE TOPN(1000, Sales)', catalog := '$SSAS_CATALOG')) TO 'ssas_sample.parquet' (FORMAT parquet); SELECT count(*) FROM 'ssas_sample.parquet';"
```

Expected: 1000 (or the table's row count if smaller). Delete `ssas_sample.parquet` afterwards if it holds real data.

## 12. Clean up

```bash
unset SSAS_PASS
kdestroy 2>/dev/null || true
```

## Results form

Fill this in and bring it back. Write the exact error text wherever something failed.

| Item | Result |
|---|---|
| Date run | |
| Linux distribution and version | |
| SSAS version, and Tabular or Multidimensional | |
| Step 1: port reachable | |
| Step 3: option A (copied) or B (built) | |
| Step 5: extension loads | |
| Step 6: NTLM connects | |
| Step 6b: Kerberos connects (if tried) | |
| Step 7: discovery returns cubes / measures / tables | |
| Step 8: DAX TOPN works | |
| Step 8: full-table DAX, rows and seconds | |
| Step 8: column types from DESCRIBE | |
| Step 9: MDX works, column naming | |
| Step 10: ATTACH and SELECT work | |
| Step 11: Parquet export works | |
| Anything surprising | |

**Verdict:** works | works with caveats | doesn't work
