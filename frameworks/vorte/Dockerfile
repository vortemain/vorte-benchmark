FROM python:3.13-slim AS builder

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential curl git && rm -rf /var/lib/apt/lists/*

RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
ENV PATH="/root/.cargo/bin:${PATH}"

COPY vorte-framework/ /build/vorte-framework/

WORKDIR /build/vorte-framework
RUN pip install --no-cache-dir maturin && maturin build --release
RUN cp /build/vorte-framework/target/wheels/*.whl /tmp/vorte.whl 2>/dev/null || true

WORKDIR /build/app
COPY frameworks/vorte/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
RUN if [ -f /tmp/vorte.whl ]; then pip install --no-cache-dir /tmp/vorte.whl; fi

FROM python:3.13-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    libgcc-s1 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=builder /usr/local/lib/python3.13/site-packages /usr/local/lib/python3.13/site-packages
COPY --from=builder /usr/local/bin /usr/local/bin
COPY frameworks/vorte/app.py .

EXPOSE 8000

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-access-log"]
