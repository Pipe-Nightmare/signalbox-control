<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/signalbox-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/brand/signalbox-light.png">
  <img src="docs/brand/signalbox-light.png" alt="Signalbox routed S logo" width="112" height="112">
</picture>

# Signalbox Control

**Know what is running. See what is waiting.**

A native macOS dashboard for your verification fleet.

<p>
    <img src="https://img.shields.io/badge/SwiftUI-native-0A84FF?style=flat-square&amp;labelColor=24292f" alt="SwiftUI native">
    <img src="https://img.shields.io/badge/macOS-14%2B-59636e?style=flat-square&amp;labelColor=24292f" alt="macOS 14 and later">
    <img src="https://img.shields.io/badge/status-in%20development-8064b8?style=flat-square&amp;labelColor=24292f" alt="Status: in development">
</p>

[Documentation](docs/README.md) · [Design](SPEC.md) · [Roadmap](ROADMAP.md)

</div>

---

Control is the centre of Signalbox: a quiet view of test work across your Macs, designed to keep the controller in charge of the final result.

- **See the fleet** — machines, active jobs and recent outcomes.
- **Understand the wait** — resource queues, blockers and observation age.
- **Keep one authority** — coordinate testing within the existing verification process.

### Development preview

The native fixture preview is implemented. Live observation, persistent coordination and remote dispatch remain in development.
Setup, implementation notes and current limitations live in the [documentation](docs/README.md).

---

<p align="center">
  <sub>PART OF SIGNALBOX</sub><br>
  <a href="https://github.com/Pipe-Nightmare/signalbox-core">Core</a> · <a href="https://github.com/Pipe-Nightmare/signalbox-control"><strong>Control</strong></a> · <a href="https://github.com/Pipe-Nightmare/signalbox-worker">Worker</a>
</p>
