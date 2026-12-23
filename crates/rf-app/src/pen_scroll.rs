//! Hold the pen's middle button to scroll the pane under the original press.
use gpui_kit::*;
use std::time::Instant;

struct Drag {
    window: AnyWindowHandle,
    down: MouseDownEvent,
    vertical: ScrollHandle,
    horizontal: ScrollHandle,
    moved: bool,
    last: Instant,
}

#[derive(Default)]
struct Pen {
    drag: Option<Drag>,
    replay: bool,
}
impl Global for Pen {}

fn outside(dx: f32, dy: f32) -> bool { dx.abs().max(dy.abs()) > 6. }

fn step(delta: f32, dt: f32) -> f32 {
    let distance = (delta.abs() - 6.).clamp(0., 320.);
    delta.signum() * distance * (3. + distance * 0.04) * dt.min(0.05)
}

fn advance(window: &mut Window, cx: &mut App) {
    let state = cx.default_global::<Pen>();
    let Some(d) = &mut state.drag else { return };
    if d.window != window.window_handle() { return; }
    if !window.is_window_active() || !window.is_window_hovered() {
        state.drag = None;
        return;
    }
    let p = window.mouse_position();
    let dx = f32::from(p.x - d.down.position.x);
    let dy = f32::from(p.y - d.down.position.y);
    d.moved |= outside(dx, dy);
    let dt = d.last.elapsed().as_secs_f32();
    d.last = Instant::now();
    let mut changed = false;
    for (handle, horizontal, delta) in [(&d.vertical,false,dy), (&d.horizontal,true,dx)] {
        let mut pos = handle.offset();
        let max = handle.max_offset();
        let (offset, limit) = if horizontal { (&mut pos.x, max.x) } else { (&mut pos.y, max.y) };
        if limit <= px(0.) { continue; }
        let next = (*offset - px(step(delta,dt))).clamp(-limit, px(0.));
        if next != *offset {
            *offset = next;
            handle.set_offset(pos);
            changed = true;
        }
    }
    if changed { window.refresh(); }
    window.on_next_frame(advance);
}

fn release(ev: &MouseUpEvent, window: &mut Window, cx: &mut App) {
    if ev.button != MouseButton::Middle { return; }
    let state = cx.default_global::<Pen>();
    if !state.drag.as_ref().is_some_and(|d| d.window == window.window_handle()) { return; }
    let d = state.drag.take().unwrap();
    cx.stop_propagation();
    if !d.moved && !outside((ev.position.x-d.down.position.x).into(), (ev.position.y-d.down.position.y).into()) {
        // Existing folder, sidebar and file actions run on press. Only replay a tap,
        // after GPUI has finished dispatching the original release.
        let up = ev.clone();
        window.defer(cx, move |window, cx| {
            cx.default_global::<Pen>().replay = true;
            window.dispatch_event(PlatformInput::MouseDown(d.down), cx);
            window.dispatch_event(PlatformInput::MouseUp(up), cx);
            cx.default_global::<Pen>().replay = false;
        });
    }
}

pub(crate) trait PenScroll: InteractiveElement {
    fn pen_scroll(self, y: &ScrollHandle, x: Option<&ScrollHandle>) -> Self {
        let (vertical, horizontal) = (y.clone(), x.unwrap_or(y).clone());
        self.capture_any_mouse_down(move |ev, window, cx| {
            if ev.button != MouseButton::Middle || !cx.global::<crate::settings::Settings>().pen_scroll { return; }
            let state = cx.default_global::<Pen>();
            if state.replay { return; }
            let running = state.drag.as_ref().is_some_and(|d| d.window == window.window_handle());
            state.drag = Some(Drag { window: window.window_handle(), down: ev.clone(), moved: false,
                vertical: vertical.clone(), horizontal: horizontal.clone(), last: Instant::now() });
            cx.stop_propagation();
            if !running { window.on_next_frame(advance); }
        })
        .capture_any_mouse_up(release)
        .on_mouse_up_out(MouseButton::Middle, release)
    }
}
impl<E: InteractiveElement> PenScroll for E {}

/// Keep the bar outside the scrolling content so its thumb never scrolls away.
pub(crate) fn pane(body: impl IntoElement, handle: &ScrollHandle, id: &'static str, cx: &App) -> Div {
    let pane = div().relative().size_full().child(body);
    if cx.global::<crate::settings::Settings>().show_scrollbar {
        pane.child(gpui_kit::component::scroll::Scrollbar::vertical(handle)
            .id(id).mode(crate::folder_view::scrollbar_mode()))
    } else { pane }
}

#[cfg(test)]
mod tests {
    use super::{outside, step};
    #[test]
    fn jitter_is_a_tap_and_drag_tracks_the_pointer_direction() {
        assert!(!outside(-6., 5.));
        assert!(outside(7., 0.) && outside(0., -7.));
        assert_eq!(step(6., 0.02), 0.);
        assert!(step(40., 0.02) > 0.);
        assert_eq!(step(-40., 0.02), -step(40., 0.02));
        assert!(step(40., 0.02) < step(80., 0.02));
        assert_eq!(step(400., 1.), step(326., 0.05));
    }
}
