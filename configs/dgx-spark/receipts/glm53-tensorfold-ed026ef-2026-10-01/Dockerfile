FROM python:3.12-slim
RUN pip install --no-cache-dir aiohttp==3.11.*
COPY proxy.py /proxy.py
ENTRYPOINT ["python3", "-u", "/proxy.py"]
