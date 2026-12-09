source $::env(ISPIN_TCL)

rename runveri original_runveri
proc runveri {} {
    original_runveri
    set ::p_mode 2
    set ::c_mode 1
}

$vpanel.top.fourth.rowA.nr delete 0 end
$vpanel.top.fourth.rowA.nr insert 0 p09_commit_requires_verified
wm title . "LR2 ELCAN — $Fname"
