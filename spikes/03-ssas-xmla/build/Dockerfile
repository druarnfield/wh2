# Build image for the xmla DuckDB extension.
# manylinux_2_28 (glibc 2.28) is the base DuckDB's own linux_amd64 builds use, so the
# result loads on RHEL 8+, Ubuntu 20.04+ and Debian 11+.
FROM quay.io/pypa/manylinux_2_28_x86_64
RUN dnf install -y krb5-devel pkgconf-pkg-config git make cmake && dnf clean all
ENV HOME=/tmp
RUN git config --system --add safe.directory '*'
WORKDIR /src
