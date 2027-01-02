SRCS = $(wildcard *.txt)
PNGS = $(SRCS:.txt=.png)

# The diagrams that also get a dark-theme render, NAME_dark.png, for GitHub's dark theme (the
# README chooses between the two with a <picture> element).  To add one, name it here.
DARK_PNGS = block_diagram_dark.png fetch_diagram_dark.png io_diagram_dark.png

# The renderer: AscEE (ascee), Ken's ASCII-art to PNG/SVG generator, from PATH
ASCEE ?= ascee

all: $(PNGS) $(DARK_PNGS)

# NAME_dark.png comes from the same NAME.txt as NAME.png: "-t dark" overrides the theme the
# file names for itself.  The "-o" is needed: without it ascee names its output after the
# input and would write the dark picture over NAME.png.
%_dark.png: %.txt
	$(ASCEE) -t dark -f png -o $@ $<

%.png: %.txt
	$(ASCEE) -f png $<

# The datasheet PDF sizes a picture by its DPI, up to the full text width.  This diagram is
# nearly square and would fill a page; 240 DPI makes it 3.75 inches wide.  GitHub ignores
# the setting.  sips comes with macOS.
io_diagram.png: io_diagram.txt
	$(ASCEE) -f png $<
	sips -s dpiWidth 240 -s dpiHeight 240 $@ > /dev/null

info:
	@echo $(PNGS) $(DARK_PNGS)
