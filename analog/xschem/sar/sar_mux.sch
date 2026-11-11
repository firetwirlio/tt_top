v {xschem version=3.4.8RC file_version=1.3}
G {}
K {}
V {}
S {}
F {}
E {}
C {sky130_fd_pr/nfet_01v8.sym} 30 -130 0 0 {name=M1
W=2
L=0.15
nf=1 
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=nfet_01v8
spiceprefix=X
}
C {sky130_fd_pr/pfet_01v8.sym} 30 60 0 0 {name=M2
W=4
L=0.15
nf=1
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=pfet_01v8
spiceprefix=X
}
C {sky130_fd_pr/pfet_01v8.sym} 190 50 0 0 {name=M3
W=4
L=0.15
nf=1
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=pfet_01v8
spiceprefix=X
}
C {sky130_fd_pr/pfet_01v8.sym} 350 40 0 0 {name=M4
W=4
L=0.15
nf=1
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=pfet_01v8
spiceprefix=X
}
C {sky130_fd_pr/nfet_01v8.sym} 190 -140 0 0 {name=M5
W=2
L=0.15
nf=1 
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=nfet_01v8
spiceprefix=X
}
C {sky130_fd_pr/nfet_01v8.sym} 350 -150 0 0 {name=M6
W=2
L=0.15
nf=1 
mult=1
ad="expr('int((@nf + 1)/2) * @W / @nf * 0.29')"
pd="expr('2*int((@nf + 1)/2) * (@W / @nf + 0.29)')"
as="expr('int((@nf + 2)/2) * @W / @nf * 0.29')"
ps="expr('2*int((@nf + 2)/2) * (@W / @nf + 0.29)')"
nrd="expr('0.29 / @W ')" nrs="expr('0.29 / @W ')"
sa=0 sb=0 sd=0
model=nfet_01v8
spiceprefix=X
}
C {devices/lab_pin.sym} 50 -160 1 0 {name=p1 sig_type=std_logic lab=in_vout}
C {devices/lab_pin.sym} 210 -170 1 0 {name=p2 sig_type=std_logic lab=in_iout}
C {devices/lab_pin.sym} 370 -180 1 0 {name=p3 sig_type=std_logic lab=selb}
C {devices/lab_pin.sym} 10 -130 0 0 {name=p4 sig_type=std_logic lab=selb}
C {devices/lab_pin.sym} 50 -100 3 0 {name=p5 sig_type=std_logic lab=out}
C {devices/lab_pin.sym} 10 60 0 0 {name=p6 sig_type=std_logic lab=sel}
C {devices/lab_pin.sym} 50 90 3 0 {name=p7 sig_type=std_logic lab=out
}
C {devices/lab_pin.sym} 50 30 1 0 {name=p8 sig_type=std_logic lab=in_vout}
C {devices/lab_pin.sym} 170 -140 0 0 {name=p9 sig_type=std_logic lab=sel}
C {devices/lab_pin.sym} 210 -110 3 0 {name=p10 sig_type=std_logic lab=out
}
C {devices/lab_pin.sym} 170 50 0 0 {name=p11 sig_type=std_logic lab=selb}
C {devices/lab_pin.sym} 210 80 3 0 {name=p12 sig_type=std_logic lab=out
}
C {devices/lab_pin.sym} 210 20 1 0 {name=p13 sig_type=std_logic lab=in_iout}
C {devices/lab_pin.sym} 330 -150 0 0 {name=p14 sig_type=std_logic lab=sel}
C {devices/lab_pin.sym} 370 -120 3 0 {name=p15 sig_type=std_logic lab=vss}
C {devices/lab_pin.sym} 330 40 0 0 {name=p16 sig_type=std_logic lab=sel}
C {devices/lab_pin.sym} 370 70 3 0 {name=p17 sig_type=std_logic lab=selb}
C {devices/lab_pin.sym} 370 10 1 0 {name=p18 sig_type=std_logic lab=vdd}
C {devices/lab_pin.sym} 50 -130 2 0 {name=p19 sig_type=std_logic lab=vss}
C {devices/lab_pin.sym} 210 -140 2 0 {name=p20 sig_type=std_logic lab=vss}
C {devices/lab_pin.sym} 370 -150 2 0 {name=p21 sig_type=std_logic lab=vss}
C {devices/lab_pin.sym} 50 60 2 0 {name=p22 sig_type=std_logic lab=vdd}
C {devices/lab_pin.sym} 210 50 2 0 {name=p23 sig_type=std_logic lab=vdd}
C {devices/lab_pin.sym} 370 40 2 0 {name=p24 sig_type=std_logic lab=vdd}
C {devices/ipin.sym} 590 -160 0 0 {name=p25 lab=sel }
C {devices/ipin.sym} 580 -110 0 0 {name=p26 lab=in_vout}
C {devices/ipin.sym} 590 -70 0 0 {name=p27 lab=in_iout}
C {devices/iopin.sym} 550 -240 0 0 {name=p28 lab=vdd}
C {devices/iopin.sym} 550 -210 0 0 {name=p29 lab=vss}
C {devices/opin.sym} 550 -20 0 0 {name=p30 lab=out}
