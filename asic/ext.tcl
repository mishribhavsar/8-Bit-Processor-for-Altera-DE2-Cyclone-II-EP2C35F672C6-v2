gds read $::env(GDS)
load processor_pipe
extract unique
extract no all
extract do local
extract all
ext2spice lvs
ext2spice -o $::env(EXT)
quit -noprompt
