# ssas-test report image

The `ssas-test` image from `../container/`, plus one command: `report`. It runs your MDX and DAX files and writes a single summary that has **no data values** in it, so it can be pasted into a chat or a ticket.

Image: `ghcr.io/druarnfield/wh2-ssas-test:report`

It is built `FROM` the published `ghcr.io/druarnfield/wh2-ssas-test:duckdb-2.0.1`, so nothing is compiled and the build takes seconds. Every other command (`check`, `run`, `discover`, `sql`, `shell`, `info`) behaves exactly as in the base image.

## Use

Same `ssas.env` and folders as the base image. `SSAS_CATALOG` must be set.

```bash
docker pull ghcr.io/druarnfield/wh2-ssas-test:report

docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" \
  -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test:report report
```

With no argument it runs every `.mdx` and `.dax` file in `/queries`; pass files or a folder to choose. The report is printed and saved as `out/report.md`. The command exits non-zero if any query failed, but the report is still written.

`--user "$(id -u):$(id -g)"` lets the container write to your `out` folder. Without it the report is only printed.

## What the report holds

| Section | Content |
|---|---|
| Setup | Date, DuckDB and extension versions, login mechanism, whether the port is the default, the database name. |
| Server | SSAS version (`DISCOVER_PROPERTIES`), the database's type and compatibility level (`DBSCHEMA_CATALOGS`), and counts of visible databases, cubes and measures. |
| Each query | MDX or DAX, whether it ran, seconds, row and column counts. |
| Each column | Name and type as the extension returned them; counts of non-null, empty, integer, numeric, E-notation and timestamp values; a suggested type and a shorter name. |
| Each query | A `SELECT` that applies those types and names, and whether running it worked. |
| Failures | The error text, exactly as received. |

What it leaves out: every data value, the hostname, and the user name. It does include names of the database, columns and measures, and server error messages word for word, so read it before sharing outside the team.

## How types and names are suggested

- Every value is examined as text, since that is how the extension returns it.
- A column gets a type only if **every** non-empty value casts to it: `BIGINT`, then `DOUBLE`, then `TIMESTAMP`, then `BOOLEAN`. Otherwise it stays `VARCHAR`.
- Digits with leading zeros (such as postcodes) stay text.
- Empty text is treated as NULL when casting.
- MDX names keep their last part: `[Date].[Calendar Year].[Calendar Year].[MEMBER_CAPTION]` becomes `Calendar Year`. DAX `Sales[Amount]` becomes `Amount`. If two columns would share a name, the dimension or table name is put in front.

The suggestion is drawn from the rows the query returned. A column that is all digits today can hold text tomorrow, so treat the generated `SELECT` as a starting point.

## Caveats

- The server section depends on what the extension passes through for `DISCOVER_PROPERTIES` and `DBSCHEMA_CATALOGS`. If either is refused, the report says so and carries on.
- The whole result of each query is held on the container's disk while it is profiled, and deleted when the command ends.
- The server version lookup was corrected after its first live run and has not been re-run against a server.

## Building it yourself

```bash
docker build -t ssas-test:report spikes/03-ssas-xmla/report
```

`.github/workflows/ssas-report-image.yml` rebuilds and publishes the image whenever this folder changes. If the base image is rebuilt, re-run that workflow to pick it up.
