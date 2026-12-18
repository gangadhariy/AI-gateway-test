# Lightweight container for the standard-library mock LLM provider.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=9000

WORKDIR /app

# Install no OS build tools or third-party Python packages.
COPY requirements.txt ./requirements.txt
RUN pip install --no-cache-dir --no-deps -r requirements.txt \
    && groupadd --gid 10001 app \
    && useradd --uid 10001 --gid 10001 --no-create-home app


COPY app/mock_provider.py ./mock_provider.py

USER 10001:10001
EXPOSE 9000

CMD ["python", "mock_provider.py"]
