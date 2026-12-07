FROM python:3.12-slim
WORKDIR /app
RUN pip install --no-cache-dir opencv-python-headless numpy
COPY worker.py /app/worker.py
ENTRYPOINT ["python", "/app/worker.py"]
