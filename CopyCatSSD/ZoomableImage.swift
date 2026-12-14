import SwiftUI
import UIKit

/// A photo you can pinch (1×–6×), double-tap to zoom in/out, and drag around
/// while zoomed — the same feel as the Photos app. Built on UIScrollView,
/// which does this natively and smoothly.
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    @Binding var isZoomed: Bool
    var onTap: () -> Void = {}
    var onLongPress: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = LayoutScrollView()
        // The view starts at size zero; lay the photo out once it has a real size.
        scroll.onLayout = { [weak coordinator = context.coordinator] s in coordinator?.layout(s) }
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .clear
        scroll.decelerationRate = .fast
        // Not zoomed: let one-finger swipes go to the viewer (next photo / close).
        scroll.panGestureRecognizer.isEnabled = false

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        scroll.addSubview(imageView)
        context.coordinator.imageView = imageView

        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        scroll.addGestureRecognizer(single)
        let long = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:)))
        long.minimumPressDuration = 0.3
        scroll.addGestureRecognizer(long)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.parent = self
        guard let imageView = context.coordinator.imageView else { return }
        if imageView.image !== image {
            imageView.image = image
            // New photo: always start un-zoomed, even if a bounce was still running.
            scroll.setZoomScale(1, animated: false)
            imageView.transform = .identity
            scroll.contentOffset = .zero
            scroll.panGestureRecognizer.isEnabled = false
            context.coordinator.layout(scroll, force: true)
        } else {
            context.coordinator.layout(scroll)
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomableImage
        weak var imageView: UIImageView?
        private var lastBounds: CGSize = .zero

        init(_ parent: ZoomableImage) { self.parent = parent }

        /// Fits the image in the screen at 1× and keeps it centred at any zoom.
        func layout(_ scroll: UIScrollView, force: Bool = false) {
            guard let imageView, let img = imageView.image, scroll.bounds.width > 0 else { return }
            if force || scroll.zoomScale == 1 || lastBounds != scroll.bounds.size {
                let fit = min(scroll.bounds.width / img.size.width, scroll.bounds.height / img.size.height)
                let size = CGSize(width: img.size.width * fit, height: img.size.height * fit)
                if force || scroll.zoomScale == 1 {
                    imageView.frame = CGRect(origin: .zero, size: size)
                    scroll.contentSize = size
                }
                lastBounds = scroll.bounds.size
            }
            center(scroll)
        }

        func center(_ scroll: UIScrollView) {
            guard let imageView else { return }
            let dx = max(0, (scroll.bounds.width - imageView.frame.width) / 2)
            let dy = max(0, (scroll.bounds.height - imageView.frame.height) / 2)
            scroll.contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scroll: UIScrollView) {
            center(scroll)
            let zoomed = scroll.zoomScale > 1.01
            scroll.panGestureRecognizer.isEnabled = zoomed
            if parent.isZoomed != zoomed {
                DispatchQueue.main.async { self.parent.isZoomed = zoomed }
            }
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let scroll = g.view as? UIScrollView, let imageView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = g.location(in: imageView)
                let scale: CGFloat = 2.5
                let w = scroll.bounds.width / scale, h = scroll.bounds.height / scale
                scroll.zoom(to: CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h), animated: true)
            }
        }

        @objc func singleTap() { parent.onTap() }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            if g.state == .began { parent.onLongPress() }
        }
    }
}

/// UIScrollView that reports every layout pass (first real size, rotation…).
final class LayoutScrollView: UIScrollView {
    var onLayout: ((UIScrollView) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }
}
