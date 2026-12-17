# Adds the `report` command on top of the published ssas-test image, so the slow part
# (compiling DuckDB and the xmla extension) is not repeated. Builds in seconds.
ARG BASE=ghcr.io/druarnfield/wh2-ssas-test:duckdb-2.0.1
FROM ${BASE}
USER root
COPY ssas ssas-report /usr/local/bin/
RUN chmod +x /usr/local/bin/ssas /usr/local/bin/ssas-report \
 && bash -n /usr/local/bin/ssas && bash -n /usr/local/bin/ssas-report
USER ssas
ENTRYPOINT ["ssas"]
CMD ["help"]
