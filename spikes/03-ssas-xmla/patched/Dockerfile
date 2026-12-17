# The ssas-test image with the xmla extension built from our fork, which reads results in
# linear time; see README.md. The build stage compiles DuckDB's core once and caches it, then
# rebuilds only the extension for the commit wanted. The last stage swaps the extension into
# the published :report image.
ARG BASE=ghcr.io/druarnfield/wh2-ssas-test:report

FROM quay.io/pypa/manylinux_2_28_x86_64 AS build
ARG XMLA_REPO=https://github.com/druarnfield/xmla-extension.git
ARG DUCKDB_TAG=v2.0.1
RUN dnf install -y krb5-devel pkgconf-pkg-config git make cmake && dnf clean all
WORKDIR /src

# Layer 1, slow, cached: a full build at a fixed commit. Almost all of the time is DuckDB's
# own core, which does not change. Leave XMLA_BASE_REF alone, or this layer is rebuilt.
ARG XMLA_BASE_REF=c6112da659a7f778888e28ed3a045257201cb2f2
RUN git clone "$XMLA_REPO" . \
 && git checkout -q "$XMLA_BASE_REF" \
 && git submodule update --init --depth 1 \
 && git -C duckdb fetch --depth 1 origin tag "$DUCKDB_TAG" \
 && git -C duckdb checkout -q "$DUCKDB_TAG"
RUN OVERRIDE_GIT_DESCRIBE="$DUCKDB_TAG" cmake \
      -DEXTENSION_STATIC_BUILD=1 \
      -DDUCKDB_EXTENSION_CONFIGS=/src/extension_config.cmake \
      -DOVERRIDE_GIT_DESCRIBE="$DUCKDB_TAG" \
      -DENABLE_UNITTEST_CPP_TESTS=FALSE \
      -DENABLE_EXTENSION_AUTOLOADING=0 -DENABLE_EXTENSION_AUTOINSTALL=0 \
      -DCMAKE_BUILD_TYPE=Release -S ./duckdb -B build/release \
 && cmake --build build/release --config Release --target xmla_loadable_extension -j "$(nproc)"

# Layer 2, fast: move to the commit wanted and build again. Only the extension files that
# differ from the base commit are recompiled. Give a full commit id, not a branch name:
# Docker reuses this layer whenever the text of XMLA_REF is unchanged.
# Branch claude/linear-receive-parse: upstream c6112da plus one commit.
ARG XMLA_REF=3157422d6448085733849b2843ca54b145b9a9e3
RUN git fetch -q origin "$XMLA_REF" \
 && git checkout -q "$XMLA_REF" \
 && git log --oneline -1 \
 && cmake --build build/release --config Release --target xmla_loadable_extension -j "$(nproc)"

FROM ${BASE}
USER root
COPY --from=build /src/build/release/extension/xmla/xmla.duckdb_extension /opt/xmla/xmla.duckdb_extension
# Fail the image build if the rebuilt extension does not load into this DuckDB.
RUN duckdb -no-agent -unsigned -c "LOAD '/opt/xmla/xmla.duckdb_extension'; SELECT extension_version FROM duckdb_extensions() WHERE extension_name = 'xmla';"
USER ssas
