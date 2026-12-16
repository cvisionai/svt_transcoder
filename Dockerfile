FROM ubuntu:26.04 AS builder
ARG APT_REPO_HOST=http://archive.ubuntu.com/ubuntu/
ARG APT_PORTS_REPO_HOST=http://ports.ubuntu.com/ubuntu-ports/
ENV DEBIAN_FRONTEND=noninteractive
RUN sed -i "s;http://archive.ubuntu.com/ubuntu/;${APT_REPO_HOST};g; s;http://ports.ubuntu.com/ubuntu-ports/;${APT_PORTS_REPO_HOST};g" /etc/apt/sources.list.d/ubuntu.sources && \
    printf 'Acquire::Retries "5";\nAcquire::By-Hash "yes";\nAcquire::http::Timeout "30";\n' > /etc/apt/apt.conf.d/80-retries
RUN for i in 1 2 3; do \
      rm -rf /var/lib/apt/lists/* && \
      apt-get update && apt-get upgrade -y && \
      apt-get install --no-install-recommends -y \
              ca-certificates \
              build-essential \
              git cmake nasm mercurial \
              pkg-config openssl libssl-dev \
              libx265-dev libx264-dev libpng-dev libfreetype6-dev libdav1d-dev && \
      rm -rf /var/lib/apt/lists/* && break; \
      [ "$i" -eq 3 ] && exit 1; \
      echo "apt attempt $i failed, retrying in 10s..." >&2; sleep 10; \
    done

WORKDIR /work

# Clone repositories
RUN git clone --depth 1 --branch v4.3.1 https://github.com/AOMediaCodec/SVT-AV1.git
RUN git clone --depth 1 --branch n9.0.2 https://github.com/FFmpeg/FFmpeg ffmpeg

WORKDIR /work/SVT-AV1/Build
# Disable interprocedural optimization (LTO) to avoid GCC 13 jobserver / LTO ICEs on some platforms.
# Allow configurable parallelism.
ARG MAKE_JOBS=8
ENV MAKE_JOBS=${MAKE_JOBS}
RUN cmake .. -G"Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/cvision -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
RUN make -j"${MAKE_JOBS}" && make install

#WORKDIR /work/SVT-VP9/Build
#RUN cmake .. -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/cvision
#RUN make -j8 && make install

#WORKDIR /work
#RUN git clone https://code.videolan.org/videolan/x264.git
#WORKDIR /work/x264
#RUN ./configure --prefix=/opt/cvision --enable-shared
#RUN make -j8 && make install

#WORKDIR /work
#RUN hg clone http://hg.videolan.org/x265
#WORKDIR /work/x265/linux_build
#RUN cmake ../source -DCMAKE_INSTALL_PREFIX=/opt/cvision
#RUN make -j8 && make install

COPY files/cvision.conf /etc/ld.so.conf.d
RUN ldconfig

WORKDIR /work/ffmpeg

# Setup a temporary username for git am to run
RUN git config --global user.name DOCKER_BUILD && git config --global user.email info@cvisionai.com

# SVT-VP9 support (commented out)
#RUN git am ../SVT-VP9/ffmpeg_plugin/master-0001-Add-ability-for-ffmpeg-to-run-svt-vp9.patch

ENV PKG_CONFIG_PATH=/opt/cvision/lib/pkgconfig
RUN ./configure --prefix=/opt/cvision --enable-libdav1d --enable-libsvtav1 --enable-libfreetype --enable-libx264 --enable-libx265 --enable-openssl --enable-nonfree --enable-gpl
RUN make -j"${MAKE_JOBS}" && make install

# Remove static
RUN rm -f /opt/cvision/lib/*.a

# Build only the Bento4 tools used by this repo.
WORKDIR /work
ARG BENTO4_VERSION=v1.6.0-641
RUN git clone --depth 1 --branch "${BENTO4_VERSION}" https://github.com/axiomatic-systems/Bento4.git bento4 && \
    cmake -S bento4 -B bento4/cmakebuild -DCMAKE_BUILD_TYPE=Release && \
    cmake --build bento4/cmakebuild --target mp4dump mp4info --parallel "${MAKE_JOBS}" && \
    cp bento4/cmakebuild/mp4dump /opt/cvision/bin && \
    cp bento4/cmakebuild/mp4info /opt/cvision/bin && \
    strip /opt/cvision/bin/mp4dump /opt/cvision/bin/mp4info

FROM ubuntu:26.04 AS encoder
ARG APT_REPO_HOST=http://archive.ubuntu.com/ubuntu/
ARG APT_PORTS_REPO_HOST=http://ports.ubuntu.com/ubuntu-ports/
ENV DEBIAN_FRONTEND=noninteractive
RUN sed -i "s;http://archive.ubuntu.com/ubuntu/;${APT_REPO_HOST};g; s;http://ports.ubuntu.com/ubuntu-ports/;${APT_PORTS_REPO_HOST};g" /etc/apt/sources.list.d/ubuntu.sources && \
    printf 'Acquire::Retries "5";\nAcquire::By-Hash "yes";\nAcquire::http::Timeout "30";\n' > /etc/apt/apt.conf.d/80-retries
# Use Ubuntu's supported GNU provider instead of vulnerable rust-coreutils.
RUN for i in 1 2 3; do \
      rm -rf /var/lib/apt/lists/* && \
      apt-get update && apt-get upgrade -y && \
      apt-get install --no-install-recommends -y \
              ca-certificates libx265-215 libx264-165 libpng16-16t64 libfreetype6 libssl3t64 xz-utils libdav1d7 wget && \
      apt-get install -y --no-install-recommends --allow-remove-essential \
          coreutils-from-gnu coreutils-from-uutils- rust-coreutils- && \
      rm -rf /var/lib/apt/lists/* && break; \
      [ "$i" -eq 3 ] && exit 1; \
      echo "apt attempt $i failed, retrying in 10s..." >&2; sleep 10; \
    done
COPY --from=builder /opt/cvision /opt/cvision
COPY files/cvision.conf /etc/ld.so.conf.d
COPY files/test.sh /test.sh
RUN chmod +x /test.sh


ENV PATH="/opt/cvision/bin:${PATH}"
RUN ldconfig /
