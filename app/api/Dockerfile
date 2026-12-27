FROM python:3.13.18-slim-trixie

ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /srv
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY taskboard ./taskboard
RUN python -m compileall -q taskboard

ARG APP_VERSION=dev
ENV APP_VERSION=${APP_VERSION}

# A numeric user lets Kubernetes verify runAsNonRoot.
USER 10001:10001
EXPOSE 8000
CMD ["uvicorn", "taskboard.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
