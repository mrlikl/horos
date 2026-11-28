#!/usr/bin/env python3
"""Write a synthetic CT volume for smoke-testing Horos' 2D, MPR and 3D viewers.

The volume is a water cylinder holding a bone-density sphere and an air sphere,
so window/level, MPR reslicing and volume rendering all have visible structure.
Every value is generated: no patient data is involved. UIDs are derived from a
fixed seed, so repeated runs produce identical files (and Horos treats them as
the same study).

Usage: make-phantom.py OUTPUT_DIR [--slices N] [--size N]
Requires: pydicom >= 3, numpy
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from pydicom.dataset import Dataset, FileMetaDataset
from pydicom.uid import CTImageStorage, ExplicitVRLittleEndian, generate_uid

PATIENT_ID = "HOROS-SMOKE"
SEED = "horos-smoke-phantom-v1"


@dataclass(frozen=True)
class Geometry:
    size: int = 128  # rows == columns
    slices: int = 64
    pixel_mm: float = 1.5
    slice_mm: float = 2.0


def uid(*parts: object) -> str:
    return generate_uid(entropy_srcs=[SEED, *map(str, parts)])


def volume_hu(g: Geometry) -> np.ndarray:
    """Return a (slices, size, size) int16 array in Hounsfield units."""
    z, y, x = np.mgrid[0 : g.slices, 0 : g.size, 0 : g.size].astype(np.float32)
    cx = cy = (g.size - 1) / 2
    xm, ym, zm = (x - cx) * g.pixel_mm, (y - cy) * g.pixel_mm, z * g.slice_mm
    zc = (g.slices - 1) * g.slice_mm / 2

    hu = np.full(x.shape, -1000, dtype=np.int16)  # air
    radius = 0.42 * g.size * g.pixel_mm
    hu[xm**2 + ym**2 <= radius**2] = 0  # water cylinder

    def sphere(ox: float, oy: float, oz: float, r: float) -> np.ndarray:
        return (xm - ox) ** 2 + (ym - oy) ** 2 + (zm - zc - oz) ** 2 <= r**2

    hu[sphere(-radius / 3, 0, 0, radius / 3)] = 1000  # bone
    hu[sphere(radius / 2.5, radius / 4, radius / 6, radius / 5)] = -800  # lung-like
    return hu


def slice_dataset(g: Geometry, index: int, pixels: np.ndarray) -> Dataset:
    meta = FileMetaDataset()
    meta.MediaStorageSOPClassUID = CTImageStorage
    meta.MediaStorageSOPInstanceUID = uid("sop", index)
    meta.TransferSyntaxUID = ExplicitVRLittleEndian

    ds = Dataset()
    ds.file_meta = meta
    ds.SOPClassUID = CTImageStorage
    ds.SOPInstanceUID = meta.MediaStorageSOPInstanceUID
    ds.StudyInstanceUID = uid("study")
    ds.SeriesInstanceUID = uid("series")
    ds.FrameOfReferenceUID = uid("frame")

    ds.PatientName = "Phantom^Smoke"
    ds.PatientID = PATIENT_ID
    ds.PatientBirthDate = ""
    ds.PatientSex = "O"
    ds.StudyDate = ds.SeriesDate = "20260101"
    ds.StudyTime = ds.SeriesTime = "120000"
    ds.StudyID = "1"
    ds.StudyDescription = "Horos smoke-test phantom"
    ds.SeriesDescription = "Synthetic CT volume"
    ds.AccessionNumber = ""
    ds.ReferringPhysicianName = ""
    ds.Modality = "CT"
    ds.Manufacturer = "Horos test-data"
    ds.SeriesNumber = 1
    ds.InstanceNumber = index + 1

    ds.ImagePositionPatient = [
        -(g.size - 1) / 2 * g.pixel_mm,
        -(g.size - 1) / 2 * g.pixel_mm,
        index * g.slice_mm,
    ]
    ds.ImageOrientationPatient = [1, 0, 0, 0, 1, 0]
    ds.SliceLocation = index * g.slice_mm
    ds.SliceThickness = g.slice_mm
    ds.PixelSpacing = [g.pixel_mm, g.pixel_mm]

    ds.SamplesPerPixel = 1
    ds.PhotometricInterpretation = "MONOCHROME2"
    ds.Rows = ds.Columns = g.size
    ds.BitsAllocated = 16
    ds.BitsStored = 16
    ds.HighBit = 15
    ds.PixelRepresentation = 1  # signed
    ds.RescaleIntercept = 0
    ds.RescaleSlope = 1
    ds.WindowCenter = 40
    ds.WindowWidth = 400
    ds.PixelData = pixels.astype("<i2").tobytes()
    return ds


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("output", type=Path)
    parser.add_argument("--slices", type=int, default=Geometry.slices)
    parser.add_argument("--size", type=int, default=Geometry.size)
    args = parser.parse_args()

    g = Geometry(size=args.size, slices=args.slices)
    args.output.mkdir(parents=True, exist_ok=True)
    hu = volume_hu(g)
    for i in range(g.slices):
        slice_dataset(g, i, hu[i]).save_as(args.output / f"phantom-{i:03d}.dcm", enforce_file_format=True)
    print(f"wrote {g.slices} slices ({g.size}x{g.size}) to {args.output}, PatientID {PATIENT_ID}")


if __name__ == "__main__":
    main()
