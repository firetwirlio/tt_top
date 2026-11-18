# Adds met3 pads around 9 via3 cuts in the SAR core that need wider met3
# enclosure (KLayout via3.5, 0.09 um on 2 adjacent edges). tt06-sar's own top
# cell has the same pads; our wrapper lost them. Pads copied from tt06's top,
# shifted by the core offset (+2.37, +1.08). Run inside sar_adc_wrap.
if {[cellname list self] ne "sar_adc_wrap"} {
  puts "STOP: load sar_adc_wrap first (current cell is [cellname list self])"
  return
}
set pads {
  {76.61 38.53 77.10 39.66}
  {76.60 19.76 77.15 20.90}
  {63.89 38.52 64.40 39.65}
  {63.90 19.77 64.45 20.91}
  {117.53 113.51 118.10 114.71}
  {116.11 113.51 116.68 114.71}
}
foreach p $pads {
  lassign $p x1 y1 x2 y2
  box ${x1}um ${y1}um ${x2}um ${y2}um
  paint metal3
}
select clear
puts "DONE: 6 met3 pads added. Now run: drc check; drc count total"
