"""Finder presentation only; build-time settings for dmgbuild."""
from pathlib import Path

stage = Path(defines['stage']).resolve()
format = 'UDZO'
filesystem = 'HFS+'
files = [str(stage / 'Momentum.app'), str(stage / '.support')]
symlinks = {'Applications': '/Applications'}
icon = str(stage / 'Momentum.app/Contents/Resources/MomentumPlain.icns')
background = str(stage / '.background/installer.png')
window_rect = ((160, 160), (720, 440))
icon_size = 104
text_size = 13
icon_locations = {'Momentum.app': (222, 268), 'Applications': (498, 268)}
hide = ['.support']
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
