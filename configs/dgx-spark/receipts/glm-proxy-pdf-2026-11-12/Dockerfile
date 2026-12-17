FROM python:3.12-slim
RUN pip install --no-cache-dir aiohttp==3.11.* pypdf==6.21.4
COPY proxy.py request_scan.py /
ENTRYPOINT ["python3", "-u", "/proxy.py"]
