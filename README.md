# Hardware-Accelerated Convolution Pipeline (VHDL)

This repository contains **representative RTL code excerpts** from a significantly larger FPGA-based signal-processing system.  
The full project implemented a **hardware-accelerated convolution pipeline** with DMA-driven memory interfaces, clock-domain crossing, buffering, and a pipelined multiply-accumulate datapath.

> ⚠️ **Note:** For resume and intellectual-property reasons, this repository intentionally includes **only selected modules** that demonstrate architecture, design style, and complexity. It is **not a complete buildable system**.

---

## Project Overview

The full system performs streaming convolution on input data stored in external memory using:
- Custom **DMA read/write engines**
- Parameterized **shift-register convolution buffers**
- A fully pipelined **multiply-add reduction tree**
- Memory-mapped control and status registers
- Safe clock-domain crossings between user logic and DRAM

The design was written entirely in **VHDL** and targeted FPGA deployment.

---

## Included Code (Representative Subset)

### 1. Parameterized Register & Counter Primitives
Reusable RTL building blocks used throughout the system:
- Generic-width synchronous registers
- Bidirectional counters with `full` / `empty` detection
- Clean reset and enable semantics

These components form the foundation of buffering and control logic. :contentReference[oaicite:0]{index=0}

---

### 2. Convolution Shift Buffer (`conv_buffer`)
A highly configurable convolution input buffer that:
- Implements a **shift-register chain**
- Vectorizes data for parallel MAC operations
- Supports forward or reversed output ordering
- Tracks buffer fullness using an internal counter

This module enables sliding-window convolution without external memory access. :contentReference[oaicite:1]{index=1}

---

### 3. User Application: Convolution Pipeline
The `user_app` module integrates:
- Memory-mapped control
- Kernel loading
- Signal buffering
- Convolution control and flow management
- Output saturation and DMA write-back

It orchestrates the entire convolution datapath while maintaining full pipelining and throughput. :contentReference[oaicite:2]{index=2}

---

### 4. DRAM Read DMA Engine (`dram_rd`)
A dual-clock DMA reader that:
- Safely transfers control signals across clock domains
- Reads packed 32-bit DRAM data
- Outputs streamed 16-bit samples
- Uses an asynchronous FIFO for rate matching
- Provides debug visibility into DMA state

This module demonstrates robust **clock-domain crossing, handshake FSMs, and flow control**. :contentReference[oaicite:3]{index=3}

---

## Key Technical Concepts Demonstrated

- RTL design in **VHDL**
- Parameterized, reusable hardware modules
- Streaming dataflow architecture
- Clock-domain crossing (CDC) safety
- DMA-based memory interfaces
- Hardware convolution and pipelining
- Backpressure and flow control
- Saturation arithmetic
- Debug-friendly signal instrumentation

---

## Tools & Technologies

- **Language:** VHDL-2008
- **Target:** FPGA
- **Design Style:** Modular, parameterized RTL
- **Concepts:** DMA, FIFOs, CDC, MAC pipelines, streaming DSP

---

## Why This Repo Is Partial

The full project includes:
- Vendor-specific IP
- Full memory map definitions
- Testbenches and verification infrastructure
- Platform-specific constraints and wrappers

Only select modules are shown here to:
- Preserve IP
- Keep the repository concise
- Focus on architectural and RTL proficiency

---

## Author

**Tyla Hart**  
Computer Engineering  
Digital Design & FPGA Systems

---

## License

This code is provided for **educational and portfolio demonstration purposes only**.
