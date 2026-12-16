#!/usr/bin/env python3
"""Dynamic int8 quantization of freococo.onnx (weights only).

Usage: quantize_int8.py --in freococo.onnx --out freococo-int8.onnx
"""
import argparse
import os

from onnxruntime.quantization import QuantType, quantize_dynamic


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    quantize_dynamic(args.inp, args.out, weight_type=QuantType.QInt8)
    print(f"{args.inp}: {os.path.getsize(args.inp)} bytes")
    print(f"{args.out}: {os.path.getsize(args.out)} bytes")


if __name__ == "__main__":
    main()
