# Card-management subsystem (EN_CMS): reset synchronizer into the 50 MHz CMS clock.
set_false_path -to [get_cells -quiet -hierarchical -filter {NAME =~ *inst_cms_power/crst_sync_reg[0]}]
