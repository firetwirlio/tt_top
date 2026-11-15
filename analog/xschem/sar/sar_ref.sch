v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
N 60 -50 230 -50 {lab=vref}
N 60 -80 60 -50 {lab=vref}
N 60 10 230 10 {lab=vss}
N 40 -110 40 -20 {lab=vss}
N 40 -20 40 10 {lab=vss}
N 40 10 60 10 {lab=vss}
N 60 -160 60 -140 {lab=vdd}
N 230 10 230 30 {lab=vss}
N 230 -80 230 -50 {lab=vref}
C {sky130_fd_pr/res_xhigh_po_0p35.sym} 60 -110 0 0 {name=R1
L=2.07
model=res_xhigh_po_0p35
spiceprefix=X
mult=1}
C {sky130_fd_pr/res_xhigh_po_0p35.sym} 60 -20 0 0 {name=R2
L=4.1
model=res_xhigh_po_0p35
spiceprefix=X
mult=1}
C {sky130_fd_pr/cap_mim_m3_1.sym} 230 -20 0 0 {name=C1 model=cap_mim_m3_1 W=30 L=30 MF=6 spiceprefix=X}
C {iopin.sym} 60 -160 3 0 {name=p1 lab=vdd}
C {iopin.sym} 230 30 1 0 {name=p2 lab=vss

}
C {iopin.sym} 230 -80 3 0 {name=p3 lab=vref


}
