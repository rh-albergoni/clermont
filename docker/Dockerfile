# Everything needed to work on Clermont: compiler, sources for the editor, mORMot 2 and what the tests call.
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    fp-compiler fp-units-fcl fp-units-misc fpc-source gcc libc6-dev zlib1g-dev libssl3 openssl tzdata \
    git openssh-client ca-certificates curl less procps gdb python3 python3-markdown python3-pygments mysql-client redis-server \
  && rm -rf /var/lib/apt/lists/*
COPY bin/install-mormot /tmp/install-mormot
RUN sh /tmp/install-mormot /opt/mormot2 && rm -rf /opt/mormot2/.git /tmp/install-mormot
ENV MORMOT=/opt/mormot2 FPC_EXTRA=-dNOLIBCSTATIC FPCDIR=/usr/share/fpcsrc/3.2.2
USER ubuntu
