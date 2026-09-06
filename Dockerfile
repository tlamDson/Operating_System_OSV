FROM ubuntu:22.04

RUN apt-get update && apt-get install -y \
    build-essential \
    gcc \
    binutils \
    qemu-system-x86 \
    python3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /osv

COPY . .

CMD ["make"]
