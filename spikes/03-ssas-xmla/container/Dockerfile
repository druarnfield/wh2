# Self-contained image for testing SSAS access from Linux with DuckDB + the xmla extension.
# Stage 1 builds the extension from source; stage 2 is the runtime with every dependency installed.

FROM quay.io/pypa/manylinux_2_28_x86_64 AS build
# The xmla source commit and the DuckDB release it is built against. An extension loads
# only into the exact DuckDB version it was built for, so DUCKDB_TAG must match the CLI below.
ARG XMLA_REF=c6112da659a7f778888e28ed3a045257201cb2f2
ARG DUCKDB_TAG=v2.0.1
RUN dnf install -y krb5-devel pkgconf-pkg-config git make cmake && dnf clean all
WORKDIR /src
RUN git clone https://github.com/hugr-lab/xmla-extention.git . \
 && git checkout -q "$XMLA_REF" \
 && git submodule update --init --depth 1 \
 && git -C duckdb fetch --depth 1 origin tag "$DUCKDB_TAG" \
 && git -C duckdb checkout -q "$DUCKDB_TAG"
# Only the loadable extension is built (not the DuckDB shell or test binaries), to keep the build short.
RUN OVERRIDE_GIT_DESCRIBE="$DUCKDB_TAG" cmake \
      -DEXTENSION_STATIC_BUILD=1 \
      -DDUCKDB_EXTENSION_CONFIGS=/src/extension_config.cmake \
      -DOVERRIDE_GIT_DESCRIBE="$DUCKDB_TAG" \
      -DENABLE_UNITTEST_CPP_TESTS=FALSE \
      -DENABLE_EXTENSION_AUTOLOADING=0 -DENABLE_EXTENSION_AUTOINSTALL=0 \
      -DCMAKE_BUILD_TYPE=Release -S ./duckdb -B build/release \
 && cmake --build build/release --config Release --target xmla_loadable_extension -j "$(nproc)"

FROM debian:bookworm-slim
ARG DUCKDB_TAG=v2.0.1
ARG DUCKDB_SHA256=b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca
ENV DEBIAN_FRONTEND=noninteractive
# libgssapi-krb5-2 / libkrb5-3: the Kerberos libraries the extension links.
# gss-ntlmssp: the NTLM mechanism. krb5-user: kinit/klist for the Kerberos path.
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates curl libgssapi-krb5-2 libkrb5-3 gss-ntlmssp krb5-user \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL "https://install.duckdb.org/${DUCKDB_TAG}/duckdb-cli-linux-amd64.tar.gz" -o /tmp/duckdb.tar.gz \
 && echo "${DUCKDB_SHA256}  /tmp/duckdb.tar.gz" | sha256sum -c - \
 && tar -xzf /tmp/duckdb.tar.gz -C /usr/local/bin && rm /tmp/duckdb.tar.gz
COPY --from=build /src/build/release/extension/xmla/xmla.duckdb_extension /opt/xmla/xmla.duckdb_extension
COPY ssas-test /usr/local/bin/ssas-test
COPY queries/ /opt/xmla/examples/
RUN chmod +x /usr/local/bin/ssas-test \
 && useradd -m -u 1000 ssas && mkdir -p /queries /out && chown ssas /out
# Fail the image build if the extension does not load into this DuckDB.
RUN duckdb -no-agent -unsigned -c "LOAD '/opt/xmla/xmla.duckdb_extension'; SELECT extension_version FROM duckdb_extensions() WHERE extension_name = 'xmla';"
USER ssas
WORKDIR /home/ssas
ENTRYPOINT ["ssas-test"]
CMD ["help"]
