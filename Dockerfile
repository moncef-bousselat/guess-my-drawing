FROM python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# Only what the app needs to run: the code, the pages, and every model version (config.json picks one)
COPY app.py model.py preprocess.py config.json ./
COPY static static
COPY models/*.json models/*.onnx models/
EXPOSE 8000
# Last, so a new commit does not invalidate the cached layers above
ARG GIT_SHA=dev
ENV GIT_SHA=$GIT_SHA
CMD uvicorn app:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips "*"
