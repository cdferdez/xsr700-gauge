# Bill of materials (Stage 1, prototyping)

| Item | Purpose | ~Cost | Notes |
|---|---|---|---|
| Dev board for the chosen MCU (RP2350 or ESP32-P4, TBD) | MCU | $10–40 | A full 960×320 RGB565 frame is 600 KB: more than the RP2350's 520 KB SRAM, so partial LVGL buffers or PSRAM |
| L9637D K-line transceiver (SOIC-8) + breakout | Safe 12 V K-line interface | $5 | datasheet in `docs/datasheets/` |
| SN65HVD230 or MCP2515 module | CAN (only if diag port has CAN) | $5–10 | datasheets in `docs/datasheets/` |
| USB logic analyzer (8ch, 24 MHz) | Sniff serial line | $15 | Use with PulseView / sigrok |
| Multimeter + back-probe pins | Identify wires without cutting | $25 | |
| Yamaha diagnostic connector pigtail | Non-invasive tap | $10 | Match the bike's 3- or 4-pin connector |
| ~4.6" 960×320 bar IPS display (high-nit) | UI (Redline layout) | $20–40 | Sun test before committing; its interface must match the chosen MCU |
| Automotive buck converter 12→5 V | Power | $8 | Wide input, load-dump tolerant |
| Neo-6M/M10 GPS module | Speed validation | $12 | |
| Service manual (2022+ XSR700) | Wiring diagrams | $60–120 | Buy from a Yamaha dealer |
