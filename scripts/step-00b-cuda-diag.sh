#!/bin/bash
# step-00b-cuda-diag.sh
# Diagnoses CUDA toolkit state so we know what to install/fix

echo ""
echo "========================================"
echo "  CUDA Toolkit Diagnostic"
echo "========================================"
echo ""

echo "── nvidia-smi (driver + max CUDA version) ──────────────────"
nvidia-smi | head -10
echo ""

echo "── Installed CUDA packages (dpkg) ──────────────────────────"
dpkg -l | grep -i cuda | awk '{printf "  %-40s %s\n", $2, $3}'
echo ""

echo "── nvcc search (/usr /opt /usr/local) ──────────────────────"
command -v nvcc 2>/dev/null || true
find /usr /opt /usr/local -name nvcc -type f 2>/dev/null | head -10 || echo "  nvcc not found anywhere"
echo ""

echo "── /usr/local contents (CUDA installs usually here) ────────"
ls -1 /usr/local/ 2>/dev/null
echo ""

echo "── Any CUDA libs in /usr ────────────────────────────────────"
find /usr -name "libcudart*" -type f 2>/dev/null | head -5 || echo "  libcudart not found"
echo ""

echo "── apt-cache: available cuda-toolkit packages ───────────────"
apt-cache search cuda-toolkit 2>/dev/null | grep -i '^cuda-toolkit' | head -10 || echo "  (apt cache not populated)"
echo ""

echo "========================================"
echo "  Diagnostic complete — paste output above"
echo "========================================"
echo ""
