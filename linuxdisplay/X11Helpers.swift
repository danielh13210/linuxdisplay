//
//  X11Helpers.swift
//  linuxdisplay
//
//  Created by Tinkertanker on 31/10/26.
//

import Foundation
import CoreGraphics

func createX11Window(display: OpaquePointer, width: UInt32, height: UInt32, title: String) -> Window? {
    let screen = XDefaultScreen(display)
    let rootWindow = XRootWindow(display, screen)
    
    // 1. Fetch background and border colors
    let blackPixel = XBlackPixel(display, screen)
    let whitePixel = XWhitePixel(display, screen)
    
    // 2. Spawn the window structure
    let window = XCreateSimpleWindow(
        display,
        rootWindow,
        100, 100,       // Initial X, Y positions on screen
        width, height,  // Width and Height dimensions
        1,              // Border width
        blackPixel,     // Border color
        whitePixel      // Background color
    )
    
    if window == 0 {
        print("Failed to create X11 Window.")
        return nil
    }
    
    // 3. Set the window title
    XStoreName(display, window, title)
    
    // 4. Configure input masks (Listen for Expose/redraws and Key presses)
    XSelectInput(display, window, ExposureMask | KeyPressMask | StructureNotifyMask)
    
    // 5. CRITICAL: Handle the window close button cleanly
    // This stops X11 from crashing your app when the user clicks the "X" button
    var wmDeleteWindow = XInternAtom(display, "WM_DELETE_WINDOW", False)
    XSetWMProtocols(display, window, &wmDeleteWindow, 1)
    
    // 6. Map (Display) the window on screen
    XMapWindow(display, window)
    XFlush(display) // Flush the commands to the X server instantly
    
    print("X11 Window successfully created and mapped.")
    return window
}

func drawCGImageToX11(display: OpaquePointer, window: Window, gc: GC, cgImage: CGImage) {
    let width = Int32(cgImage.width)
    let height = Int32(cgImage.height)
    
    // 1. Force the CGImage into a standard 32-bit BGRA format (native for XQuartz)
    let bytesPerPixel = 4
    let bytesPerRow = Int(width) * bytesPerPixel
    let totalBytes = bytesPerRow * Int(height)
    
    // Allocate a buffer to hold the raw pixels
    let pixelBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: totalBytes)
    defer { pixelBuffer.deallocate() } // Free memory after drawing
    
    // Create a CoreGraphics context backed by our buffer
    guard let context = CGContext(
        data: pixelBuffer,
        width: Int(width),
        height: Int(height),
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue // BGRA format
    ) else {
        print("Failed to create CGContext")
        return
    }
    
    // 2. Render the CGImage into our raw pixel buffer
    let rect = CGRect(x: 0, y: 0, width: Int(width), height: Int(height))
    context.draw(cgImage, in: rect)
    
    // 3. Create an XImage structure wrapping our memory buffer
    // ZPixmap tells X11 the image data organizes row-by-row with full pixel values
    guard let xImage = XCreateImage(
        display,
        XDefaultVisual(display, XDefaultScreen(display)),
        24,                   // Depth (24-bit color, ignoring alpha component for X11)
        Int32(ZPixmap),       // Format
        0,                    // Offset
        UnsafeMutablePointer<Int8>(OpaquePointer(pixelBuffer)), // Pointer to pixel bytes
        UInt32(width),
        UInt32(height),
        32,                   // Bitmap pad (32-bit aligned rows)
        Int32(bytesPerRow)    // Bytes per line
    ) else {
        print("Failed to create XImage")
        return
    }
    
    // Set byte orders matching standard macOS architecture
    xImage.pointee.byte_order = Int32(LSBFirst)
    xImage.pointee.bitmap_bit_order = Int32(LSBFirst)
    
    // 4. Blit the image directly onto the X11 Window
    XPutImage(
        display,
        window,
        gc,
        xImage,
        0, 0,  // Source top-left corner offset
        0, 0,  // Destination top-left corner coordinates
        UInt32(width),
        UInt32(height)
    )
    
    // 5. Clean up X11 structures
    // Crucial: Set the data pointer to nil before destroying, otherwise XDestroyImage
    // will attempt to free 'pixelBuffer', which Swift manages automatically via 'defer'.
    xImage.pointee.data = nil
    XDestroyImage(xImage)
}

func XDestroyImage(_ xImage: UnsafeMutablePointer<XImage>){
    xImage.pointee.data=nil
    _ = xImage.pointee.f.destroy_image(xImage)
}

func getX11GraphicsContext(display: OpaquePointer, window: Window) -> OpaquePointer {
    // 1. Initialize a blank XGCValues struct to store configurations
    var values = XGCValues()
    
    // 2. Define a mask indicating which configuration fields you are setting.
    // Setting it to 0 defaults everything to standard values (perfect for pure pixel blitting).
    let mask: UInt = 0
    
    // 3. Request the graphics context from the server
    guard let gc: OpaquePointer = XCreateGC(display, window, mask, &values) else {
        print("❌ Error: Failed to create X11 Graphics Context.")
        exit(1)
    }
    
    return gc
}

func setupHandlers(display: OpaquePointer, window: X11Window, close: @escaping () async -> Void, visibilityChange: @escaping (Bool) async -> Void, focusChanged: @escaping (X11Window, Bool) async -> Void, windowMoved: @escaping (X11Window, Int32, Int32, Int32, Int32) async -> Void) {
    Task {
        let mask = FocusChangeMask | StructureNotifyMask
        XSelectInput(display, window, mask)
        let wmProtocols = XInternAtom(display, "WM_PROTOCOLS", False)
        var wmDeleteWindow = XInternAtom(display, "WM_DELETE_WINDOW", False)
        XSetWMProtocols(display, window, &wmDeleteWindow, 1);
        var isMapped = false
        func updateVisibility() async {
            await visibilityChange(isMapped)
        }
        for await event in startX11EventThread(display: display, window: window) {
            switch event.type {
            case ClientMessage:
                if event.xclient.message_type == wmProtocols &&
                   Atom(event.xclient.data.l.0) == wmDeleteWindow {
                    await close()
                }
            case MapNotify:
                isMapped = true
                await updateVisibility()
            case UnmapNotify:
                isMapped = false
                await updateVisibility()
            case FocusIn:
                await focusChanged(event.xany.window,true)
            case FocusOut:
                await focusChanged(event.xany.window,false)
            case ConfigureNotify:
                let cfg = event.xconfigure
                let targetWindow = cfg.window
                
                // New top-left position and size
                let newX = cfg.x
                let newY = cfg.y
                let newWidth = cfg.width
                let newHeight = cfg.height
                
                // Forward to your per-window handler (e.g., to update the macOS AXUIElement)
                await windowMoved(event.xany.window, newX, newY, newWidth, newHeight)
            default:
                break
            }
        }
    }
}

func startX11EventThread(display: OpaquePointer, window: Window) -> AsyncStream<XEvent> {
    AsyncStream { continuation in
        let thread = Thread {
            var event = XEvent()
            while !Thread.current.isCancelled {
                XNextEvent(display, &event)
                continuation.yield(event)
            }
            continuation.finish()
        }
        thread.name = "X11EventLoop"
        thread.start()
    }
}

struct MotifWmHints {
    var flags: UInt = 0
    var functions: UInt = 0
    var decorations: UInt = 0
    var inputMode: Int = 0
    var status: UInt = 0
}

func makeWindowUndecorated(display: OpaquePointer, window: Window) {
    let property = XInternAtom(display, "_MOTIF_WM_HINTS", 0)
    guard property != None else { return }

    // MWM_HINTS_DECORATIONS = (1 << 1) = 2
    var hints = MotifWmHints(
        flags: 2,
        functions: 0,
        decorations: 0, // 0 = no border, no titlebar, no resize handles
        inputMode: 0,
        status: 0
    )

    withUnsafeBytes(of: &hints) { rawBuffer in
        guard let ptr = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        // Format is 32-bit, and MotifWmHints consists of 5 `long` (64-bit on LP64) fields -> 5 elements
        XChangeProperty(
            display,
            window,
            property,
            property,
            32,
            PropModeReplace,
            ptr,
            5
        )
    }
}

func moveX11Window(display: OpaquePointer, window: Window, x: Int32, y: Int32) {
    XMoveWindow(display, window, x, y)
    XFlush(display)
}

typealias X11Window=Window
