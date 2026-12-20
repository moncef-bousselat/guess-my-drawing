FROM python:3.13-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
# v2's licence does not clearly allow republishing it, so it is not in git: download it, pinned and checked
ADD --checksum=sha256:7f75b9ae64fc07da1ebad845b20be8d54f9fa04796927ddc7d27c7745727416a \
    https://huggingface.co/Xenova/quickdraw-mobilevit-small/resolve/ceb1c5cc6d623c6cffac36dca08c1903ba879755/onnx/model.onnx models/v2.onnx
# Only what the app needs to run: the code, the pages, and every model version (config.json picks one)
COPY app.py model.py preprocess.py config.json ./
COPY static static
COPY models/*.json models/*.onnx models/
EXPOSE 8000
# Last, so a new commit does not invalidate the cached layers above
ARG GIT_SHA=dev
ENV GIT_SHA=$GIT_SHA
CMD uvicorn app:app --host 0.0.0.0 --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips "*"
