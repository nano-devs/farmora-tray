# Printer drivers bundled in FarmoraSetup.exe

Put one folder (an unzipped driver package) or one vendor installer per driver here, for example:

```text
installer/drivers/
  LX-310_Drv_Ver1_1497909/
  LQ-310_Drv_Ver1_1509704/
```

Every build of `FarmoraSetup.exe` bundles what is in this folder (this README is left out). The setup installs the `.inf` files that fit the PC (64- or 32-bit) silently, and opens a vendor installer when a folder has no usable `.inf`. See `docs/ON-SITE-SETUP.md`, section 2.A.

Drivers can also be added without a new build: put a `drivers\` folder next to `FarmoraSetup.exe` on the USB stick. It is added to the bundled drivers.

Check the vendor's license allows keeping its driver in this repository before you commit it.
