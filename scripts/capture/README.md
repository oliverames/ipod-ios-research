# Capture tools

Python scripts that made the picture sets of the iPod's interface. They drive `ipodsim` and need Pillow. Run them from the folder named in `IPODSIM_WORK`, with test disks called `capture-5G.img`, `capture-5.5G.img` and `empty-…` in `~/Library/Application Support/iPodSim/Disks`. Fill the disks with sample data only.

1. `capture.py MODEL GROUP` takes the screens of one group. The groups are the functions in the file.
2. `extra.py MODEL` adds star ratings, and `lev.py MODEL MILLIVOLTS` one battery level.
3. `folder.py` cuts the interface pieces with `elements.py` and builds the finished folders on the Desktop.
4. `readme.py stills OUT` and `readme.py demo OUT` take the screens behind the pictures in `docs/images`.

The picture sets are Apple's artwork, so they stay out of this repository. Only the few in `docs/images` are in it.
