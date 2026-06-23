FROM ubuntu:24.04

# 1. Install prerequisites
RUN apt-get update && apt-get install -y \
    curl \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# 2. Set working directory
WORKDIR /workspace

# 3. Install Antigravity CLI
RUN curl -fsSL https://antigravity.google/cli/install.sh | bash
ENV PATH="/root/.local/bin:${PATH}"

# 4. Copy entrypoint that seeds default settings on first run
#    (only writes settings.json if the volume-mounted dir is empty/new)
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
CMD ["agy"]