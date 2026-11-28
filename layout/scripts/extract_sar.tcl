# Run with the SKY130A tech file loaded and a fresh working directory.
if {[lindex [tech lambda] 1] < 2} {scalegrid 1 2}
drc off
gds read $::env(SAR_GDS)
load sar_adc_wrap
select top cell
flatten sar_flat
load sar_flat
select top cell
extract all
feedback save extraction.feedback
ext2spice lvs
ext2spice cthresh 0.01
ext2spice -o sar_pex.spice sar_flat
quit -noprompt
