FROM python:3.13-slim

WORKDIR /app

RUN pip install --no-cache-dir \
    vorte>=1.1.0 \
    uvicorn[standard]>=0.32.0

COPY frameworks/vorte/app.py .

EXPOSE 8000

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-access-log"]
