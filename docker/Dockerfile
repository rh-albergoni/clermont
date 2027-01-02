# sources: what is only read. mORMot 2 is compiled with each project; the sources of Free Pascal are for the editor
FROM ubuntu:24.04 AS sources
RUN apt-get update && apt-get install -y --no-install-recommends fpc-source git ca-certificates
COPY bin/install-mormot /tmp/install-mormot
RUN sh /tmp/install-mormot /tmp/mormot2 \
  && mkdir -p /out/opt/mormot2 && cp -r /tmp/mormot2/src /tmp/mormot2/LICENCE.md /out/opt/mormot2/ \
  && cd /usr/share/fpcsrc/3.2.2 && mkdir -p /out/usr/share/fpcsrc/3.2.2/rtl /out/usr/share/fpcsrc/3.2.2/packages \
  && cp -r rtl/inc rtl/objpas rtl/unix rtl/linux rtl/x86_64 rtl/charmaps /out/usr/share/fpcsrc/3.2.2/rtl/ \
  && cp -r packages/rtl-console packages/rtl-extra packages/rtl-generics packages/rtl-objpas packages/fcl-base packages/fcl-json \
    packages/fcl-xml packages/fcl-process packages/fcl-net packages/hash packages/paszlib packages/pthreads packages/regexpr \
    /out/usr/share/fpcsrc/3.2.2/packages/

# project: what a project runs on, with the framework inside. "clermont new" and the ./clermont of the project use it
FROM ubuntu:24.04 AS project
# libgcc-13-dev has the files that go at the start of each executable
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    fp-compiler fp-units-fcl fp-units-misc libgcc-13-dev libc6-dev zlib1g-dev libssl3 libsqlite3-0 ca-certificates tzdata \
  && echo -Fl/usr/lib/gcc/x86_64-linux-gnu/13 >> /etc/fpc.cfg && rm -rf /var/lib/apt/lists/* /usr/share/doc /usr/share/man
COPY --from=sources /out/ /
ENV MORMOT=/opt/mormot2 FPC_EXTRA=-dNOLIBCSTATIC FPCDIR=/usr/share/fpcsrc/3.2.2 LANG=C.UTF-8
COPY LICENSE /opt/clermont/
COPY src /opt/clermont/src
COPY cli /opt/clermont/cli
COPY stubs /opt/clermont/stubs
COPY skeleton /opt/clermont/skeleton
COPY bin/new-project bin/setup-vscode /opt/clermont/bin/
# compiles the clermont tool now, so that the first command does not wait. The version tells the editor files apart
RUN CLERMONT_HOME=/opt/clermont sh /opt/clermont/cli/run.sh list >/dev/null \
  && test -x /opt/clermont/build/clermont/clermont \
  && find /opt/clermont /opt/mormot2 -type f | sort | xargs cat | sha256sum | cut -c1-16 > /opt/clermont/version
ENV CLERMONT_HOME=/opt/clermont HOME=/tmp
USER ubuntu

# dev: to work on the framework itself, with what its tests and the documentation call
FROM ubuntu:24.04 AS dev
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    fp-compiler fp-units-fcl fp-units-misc libgcc-13-dev libc6-dev zlib1g-dev libssl3 libsqlite3-0 ca-certificates tzdata \
    git curl less procps openssl openssh-client gdb python3 python3-markdown python3-pygments redis-server \
  && echo -Fl/usr/lib/gcc/x86_64-linux-gnu/13 >> /etc/fpc.cfg && rm -rf /var/lib/apt/lists/*
COPY --from=sources /out/ /
ENV MORMOT=/opt/mormot2 FPC_EXTRA=-dNOLIBCSTATIC FPCDIR=/usr/share/fpcsrc/3.2.2 LANG=C.UTF-8
USER ubuntu
