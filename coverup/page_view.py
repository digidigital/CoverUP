"""
Viewport rendering for CoverUP PDF.

Only the visible part of a page is scaled and handed to Tk, and the Graph
widget never grows beyond the visible area. This keeps zooming fast for large
pages, because the cost depends on the window size and not on the page size.
"""

# Space to the right of the page inside the scrollable area
EXTRA_WIDTH = 40


class PageView:
    """Shows the visible region of an ImageContainer on the Graph element."""

    def __init__(self, window):
        window.refresh()
        column = window['-GRAPH_COLUMN-']
        self.element = window['-GRAPH-']
        self.graph = self.element.Widget
        self.viewport = column.Widget.canvas
        self.frame_id = column.Widget.frame_id
        self.container = None
        self.item = None
        self.photo = None  # Keep a reference, Tk does not
        self.region = None
        self.pending = None  # Scheduled redraw, see schedule()
        self.shown_size = None  # Page size in pixels as currently displayed
        self.zoom_anchor = None  # Screen position that stays fixed, None = center

        # Remember the padding around the graph, it becomes part of the scroll region
        frame = column.Widget.TKFrame
        self.offset_x = self.graph.winfo_rootx() - frame.winfo_rootx()
        self.offset_y = self.graph.winfo_rooty() - frame.winfo_rooty()
        self.extra_height = frame.winfo_reqheight() - self.graph.winfo_reqheight()

        # Let the graph fill the frame
        widget = self.graph
        while widget is not frame:
            widget.pack_configure(fill='both', expand=True, padx=0, pady=0)
            widget = widget.master

        # Scroll the content of the graph instead of moving the graph itself.
        # The mouse wheel handlers of the column call these methods, too.
        for name in ('xview', 'yview', 'xview_scroll', 'yview_scroll',
                     'xview_moveto', 'yview_moveto'):
            setattr(self.viewport, name, getattr(self.graph, name))
        self.viewport.configure(xscrollcommand='', yscrollcommand='')
        column.hsb.configure(command=self.graph.xview)
        column.vsb.configure(command=self.graph.yview)
        # Tk calls these on scrolling and on size changes, before repainting
        self.graph.configure(
            xscrollcommand=lambda *pos: self._on_scroll(column.hsb, pos),
            yscrollcommand=lambda *pos: self._on_scroll(column.vsb, pos)
        )

        # Report mouse positions relative to the page, not to the visible area
        convert = self.element._convert_canvas_xy_to_xy
        self.element._convert_canvas_xy_to_xy = lambda x, y: convert(
            int(self.graph.canvasx(x)), int(self.graph.canvasy(y)))
        self.graph.bind('<ButtonPress-1>', self._on_press)
        self.graph.bind('<ButtonRelease-1>', self._on_release)

    def show(self, container):
        """Display a page on the (erased) graph. Returns the canvas item id."""
        first_page = self.container is None
        zoomed = self.container is container and self.shown_size != container.scaled_size
        fixed_point = self._get_fixed_point() if zoomed else None
        self.container = container
        self.shown_size = container.scaled_size
        self.region = None
        self.item = self.graph.create_image((0, 0), anchor='nw')
        self.update_layout()
        if first_page:
            self.graph.xview_moveto(0)
            self.graph.yview_moveto(0)
        elif zoomed:
            self._scroll_to_fixed_point(*fixed_point)
        self._render(self._visible_region())
        return self.item

    def clear(self):
        """Forget the current page, e.g. before its images are closed."""
        self.container = None
        self.photo = None

    def schedule(self, redraw):
        """
        Call redraw as soon as no more input events are waiting.

        Fast zoom steps are combined into a single redraw this way.
        """
        if self.pending is None:
            self.graph.after_idle(self.flush)
        self.pending = redraw

    def flush(self):
        """Run a scheduled redraw now."""
        redraw, self.pending = self.pending, None
        if redraw is not None:
            redraw()

    def _get_fixed_point(self):
        """Return the anchor in the viewport and its relative position on the page."""
        view_width = self.viewport.winfo_width()
        view_height = self.viewport.winfo_height()
        x, y = view_width / 2, view_height / 2
        if self.zoom_anchor is not None:
            mouse_x = self.zoom_anchor[0] - self.viewport.winfo_rootx()
            mouse_y = self.zoom_anchor[1] - self.viewport.winfo_rooty()
            if 0 <= mouse_x < view_width and 0 <= mouse_y < view_height:
                x, y = mouse_x, mouse_y
        width, height = self.shown_size
        page_x = (self.graph.canvasx(0) + x) / width
        page_y = (self.graph.canvasy(0) + y) / height
        return x, y, min(max(page_x, 0), 1), min(max(page_y, 0), 1)

    def _scroll_to_fixed_point(self, x, y, page_x, page_y):
        """Scroll so that the given point of the page is at (x, y) in the viewport."""
        width, height = self.shown_size
        total_width = width + EXTRA_WIDTH
        total_height = height + self.extra_height
        # Limit here, the graph widget may not have its new size yet
        left = min(page_x * width - x + self.offset_x,
                   total_width - self.viewport.winfo_width())
        top = min(page_y * height - y + self.offset_y,
                  total_height - self.viewport.winfo_height())
        self.graph.xview_moveto(max(0, left) / total_width)
        self.graph.yview_moveto(max(0, top) / total_height)

    def update_layout(self):
        """Adjust scroll region and widget size to page, zoom and window size."""
        if self.container is None:
            return
        width, height = self.container.scaled_size
        width += EXTRA_WIDTH
        height += self.extra_height
        self.graph.configure(scrollregion=(
            -self.offset_x, -self.offset_y, width - self.offset_x, height - self.offset_y))
        self.viewport.itemconfigure(
            self.frame_id,
            width=min(width, self.viewport.winfo_width()),
            height=min(height, self.viewport.winfo_height()))

    def _on_press(self, event):
        # The graph also covers the padding around the page, ignore clicks there
        if self.container is None:
            return
        width, height = self.container.scaled_size
        if (0 <= self.graph.canvasx(event.x) < width
                and 0 <= self.graph.canvasy(event.y) < height):
            self.element.button_press_call_back(event)

    def _on_release(self, event):
        if self.element.MouseButtonDown:
            self.element.button_release_call_back(event)

    def _on_scroll(self, scrollbar, position):
        scrollbar.set(*position)
        if self.container is None or self.pending is not None:
            return
        visible = self._visible_region()
        done = self.region
        if (done is None or visible[0] < done[0] or visible[1] < done[1]
                or visible[2] > done[2] or visible[3] > done[3]):
            # Render some extra height so that not every scroll step has to render
            self._render(self._visible_region(margin=self.viewport.winfo_height() // 2))

    def _visible_region(self, margin=0):
        """Return the visible part of the page as (left, top, right, bottom)."""
        page_width, page_height = self.container.scaled_size
        view_width = self.viewport.winfo_width()
        view_height = self.viewport.winfo_height()
        left = max(0, min(int(self.graph.canvasx(0)), page_width - 1))
        top = max(0, min(int(self.graph.canvasy(0)), page_height - 1))
        return (left, max(0, top - margin),
                min(page_width, left + view_width),
                min(page_height, top + view_height + margin))

    def _render(self, region):
        photo = self.container.tk_photo(self.graph, region)
        self.graph.coords(self.item, region[0], region[1])
        self.graph.itemconfigure(self.item, image=photo)
        self.photo = photo
        self.region = region
