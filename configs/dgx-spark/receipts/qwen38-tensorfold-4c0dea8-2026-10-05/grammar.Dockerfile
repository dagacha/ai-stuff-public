# Local addition (2026-10-05): structured output for the stock recipe image (upstream issue #18).
FROM tensorfold-qwen38:v0.6.1
RUN pip install --no-cache-dir "xgrammar==0.2.8" && python -c "import xgrammar, tensorfold; print(tensorfold.__version__)"
LABEL local.addition="xgrammar==0.2.8"
