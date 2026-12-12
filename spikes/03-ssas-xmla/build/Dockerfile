# Build image for the xmla DuckDB extension.
# manylinux_2_28 is an old-glibc base, so the result is portable: the built extension
# needs glibc 2.25 or newer (RHEL 8+, Ubuntu 18.04+, Debian 10+).
FROM quay.io/pypa/manylinux_2_28_x86_64
RUN dnf install -y krb5-devel pkgconf-pkg-config git make cmake && dnf clean all
ENV HOME=/tmp
RUN git config --system --add safe.directory '*'
WORKDIR /src
