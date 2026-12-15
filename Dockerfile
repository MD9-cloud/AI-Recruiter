FROM python:3.12-slim

WORKDIR /app
COPY server/requirements.txt server/requirements.txt
RUN pip install --no-cache-dir -r server/requirements.txt
COPY server server
COPY ai_module ai_module

RUN useradd --system --uid 10001 recruiter && mkdir /data && chown recruiter /data
USER recruiter
ENV RECRUITER_DB=/data/recruiter.sqlite3 \
    RECRUITER_DEMO=0 \
    RECRUITER_AI_MODE=live
VOLUME ["/data"]
EXPOSE 8000
CMD ["python", "-m", "uvicorn", "server.main:app", "--host", "0.0.0.0", "--port", "8000"]
