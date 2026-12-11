import Foundation
import Photos
import ImageIO
import AVFoundation
import CoreLocation
import UniformTypeIdentifiers

// Metadata lengkap ala panel info Apple Photos. Semua field optional agar
// JSON indeks lama (tanpa field ini) tetap bisa di-decode.
struct MediaMetadata: Codable, Equatable {
    var pixelWidth: Int?
    var pixelHeight: Int?
    var formatName: String?
    var deviceMake: String?
    var deviceModel: String?
    var lensModel: String?
    var focalLengthMM: Double?
    var focalLength35MM: Double?
    var aperture: Double?
    var iso: Int?
    var shutterSeconds: Double?
    var exposureBiasEV: Double?
    var flashFired: Bool?
    var orientation: Int?
    var latitude: Double?
    var longitude: Double?
    var placeName: String?
    var durationSeconds: Double?
    var frameRate: Double?
    var codecName: String?
    var assetTraits: [String]?
    var captureDate: Date?
    // True bila reverse geocode sudah pernah dicoba untuk koordinat ini,
    // berhasil atau tidak, agar tidak diulang tiap item dibuka.
    var placeNameChecked: Bool?

    var megapixels: Double? {
        guard let w = pixelWidth, let h = pixelHeight, w > 0, h > 0 else { return nil }
        return Double(w * h) / 1_000_000
    }

    var deviceName: String? {
        let parts = [deviceMake, deviceModel].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        if parts.count == 2, parts[1].lowercased().hasPrefix(parts[0].lowercased()) {
            return parts[1]
        }
        return parts.joined(separator: " ")
    }

    // Nama tempat singkat untuk header viewer: paling banyak dua bagian
    // pertama dari placeName, misal daerah dan kecamatan atau kabupaten.
    // Alamat lengkap tidak pernah ditampilkan di header.
    var shortPlaceName: String? {
        guard let placeName else { return nil }
        let parts = placeName.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(where: { $0.lowercased() == part.lowercased() }) {
            unique.append(part)
        }
        guard !unique.isEmpty else { return nil }
        return Array(unique.prefix(2)).joined(separator: ", ")
    }

    mutating func mergeMissing(from other: MediaMetadata) {
        if pixelWidth == nil { pixelWidth = other.pixelWidth }
        if pixelHeight == nil { pixelHeight = other.pixelHeight }
        if formatName == nil { formatName = other.formatName }
        if deviceMake == nil { deviceMake = other.deviceMake }
        if deviceModel == nil { deviceModel = other.deviceModel }
        if lensModel == nil { lensModel = other.lensModel }
        if focalLengthMM == nil { focalLengthMM = other.focalLengthMM }
        if focalLength35MM == nil { focalLength35MM = other.focalLength35MM }
        if aperture == nil { aperture = other.aperture }
        if iso == nil { iso = other.iso }
        if shutterSeconds == nil { shutterSeconds = other.shutterSeconds }
        if exposureBiasEV == nil { exposureBiasEV = other.exposureBiasEV }
        if flashFired == nil { flashFired = other.flashFired }
        if orientation == nil { orientation = other.orientation }
        if latitude == nil { latitude = other.latitude }
        if longitude == nil { longitude = other.longitude }
        if placeName == nil { placeName = other.placeName }
        if durationSeconds == nil { durationSeconds = other.durationSeconds }
        if frameRate == nil { frameRate = other.frameRate }
        if codecName == nil { codecName = other.codecName }
        if assetTraits == nil { assetTraits = other.assetTraits }
        if captureDate == nil { captureDate = other.captureDate }
        if placeNameChecked == nil { placeNameChecked = other.placeNameChecked }
    }
}

enum MetadataExtractor {

    // Info dasar dari PHAsset tanpa membuka file original.
    static func basic(asset: PHAsset, fileName: String) -> MediaMetadata {
        var meta = MediaMetadata()
        meta.pixelWidth = asset.pixelWidth > 0 ? asset.pixelWidth : nil
        meta.pixelHeight = asset.pixelHeight > 0 ? asset.pixelHeight : nil
        meta.formatName = formatName(forFileName: fileName)
        meta.captureDate = saneCaptureDate(asset.creationDate)
        if asset.mediaType == .video {
            meta.durationSeconds = asset.duration > 0 ? asset.duration : nil
        }
        if let location = asset.location {
            meta.latitude = location.coordinate.latitude
            meta.longitude = location.coordinate.longitude
        }
        var traits: [String] = []
        let subtypes = asset.mediaSubtypes
        if subtypes.contains(.photoScreenshot) { traits.append("Tangkapan layar") }
        if subtypes.contains(.photoLive) { traits.append("Live Photo") }
        if subtypes.contains(.photoPanorama) { traits.append("Panorama") }
        if subtypes.contains(.photoHDR) { traits.append("HDR") }
        if subtypes.contains(.photoDepthEffect) { traits.append("Mode potret") }
        if subtypes.contains(.videoHighFrameRate) { traits.append("Gerak lambat") }
        if subtypes.contains(.videoTimelapse) { traits.append("Selang waktu") }
        if subtypes.contains(.videoCinematic) { traits.append("Sinematik") }
        if !traits.isEmpty { meta.assetTraits = traits }
        return meta
    }

    static func formatName(forFileName fileName: String) -> String? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "heic", "heif": return "HEIF"
        case "jpg", "jpeg": return "JPEG"
        case "png": return "PNG"
        case "gif": return "GIF"
        case "webp": return "WebP"
        case "dng": return "DNG"
        case "tif", "tiff": return "TIFF"
        case "mov": return "MOV"
        case "mp4", "m4v": return "MP4"
        case "mp3": return "MP3"
        case "m4a": return "M4A"
        case "pdf": return "PDF"
        case "zip": return "ZIP"
        default: return ext.isEmpty ? nil : ext.uppercased()
        }
    }

    // Ekstrak dari file original, dilengkapi info PHAsset bila ada.
    static func extract(fileURL: URL, kind: ItemKind, asset: PHAsset?) async -> MediaMetadata {
        var meta = MediaMetadata()
        meta.formatName = formatName(forFileName: fileURL.lastPathComponent)
        if kind == .photo {
            mergeImageProperties(fileURL: fileURL, into: &meta)
        } else if kind == .video {
            await mergeVideoProperties(fileURL: fileURL, into: &meta)
        }
        if let asset {
            var fromAsset = basic(asset: asset, fileName: fileURL.lastPathComponent)
            fromAsset.mergeMissing(from: meta)
            meta = fromAsset
            // Nilai dari file (EXIF) lebih akurat untuk dimensi tampil.
            if meta.pixelWidth == nil { meta.pixelWidth = asset.pixelWidth > 0 ? asset.pixelWidth : nil }
            if meta.pixelHeight == nil { meta.pixelHeight = asset.pixelHeight > 0 ? asset.pixelHeight : nil }
        }
        await fillPlaceName(&meta)
        return meta
    }

    // Ekstrak susulan untuk item lama yang hanya punya localIdentifier.
    static func extract(asset: PHAsset, fileName: String, kind: ItemKind) async -> MediaMetadata {
        var meta = basic(asset: asset, fileName: fileName)
        if kind == .photo {
            if let data = await requestImageData(asset: asset) {
                mergeImageProperties(data: data, into: &meta)
            }
        } else if kind == .video {
            if let avAsset = await requestAVAsset(asset: asset) {
                await mergeVideoProperties(avAsset: avAsset, into: &meta)
            }
        }
        await fillPlaceName(&meta)
        return meta
    }


    // Tanggal metadata yang tidak masuk akal diabaikan agar item tidak
    // hilang dari pengelompokan; pemanggil jatuh ke tanggal upload.
    static func saneCaptureDate(_ date: Date?) -> Date? {
        guard let date else { return nil }
        let earliest = Date(timeIntervalSince1970: 631_152_000) // 1990-01-01 UTC
        let latest = Date().addingTimeInterval(48 * 3600)
        guard date >= earliest, date <= latest else { return nil }
        return date
    }

    // Ekstrak tanggal ambil foto secara sinkron saat impor, tanpa geocode.
    // Video ditangani jalur async extract() sebelum caption dibuat.
    static func captureDate(fileURL: URL, kind: ItemKind) -> Date? {
        guard kind == .photo else { return nil }
        var meta = MediaMetadata()
        mergeImageProperties(fileURL: fileURL, into: &meta)
        return meta.captureDate
    }

    static func captureDate(data: Data, kind: ItemKind) -> Date? {
        guard kind == .photo else { return nil }
        var meta = MediaMetadata()
        mergeImageProperties(data: data, into: &meta)
        return meta.captureDate
    }

    private static func parseExifDate(_ text: String?, offset: String?) -> Date? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let offset, !offset.trimmingCharacters(in: .whitespaces).isEmpty {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            if let date = formatter.date(from: trimmed + offset.trimmingCharacters(in: .whitespaces)) {
                return saneCaptureDate(date)
            }
        }
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.timeZone = .current
        return saneCaptureDate(formatter.date(from: trimmed))
    }

    private static func parseVideoDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: trimmed) { return saneCaptureDate(date) }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: trimmed) { return saneCaptureDate(date) }
        // Bentuk QuickTime lama, contoh 2026-12-05T14:39:00+0700.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd HH:mm:ssZ",
                       "yyyy:MM:dd HH:mm:ss"] {
            formatter.dateFormat = format
            formatter.timeZone = .current
            if let date = formatter.date(from: trimmed) {
                return saneCaptureDate(date)
            }
        }
        return nil
    }

    static func fillPlaceName(_ meta: inout MediaMetadata) async {
        guard meta.placeName == nil, meta.placeNameChecked != true,
              let lat = meta.latitude, let lon = meta.longitude,
              lat >= -90, lat <= 90, lon >= -180, lon <= 180,
              !(lat == 0 && lon == 0) else { return }
        // Ditandai sudah dicoba sebelum panggilan jaringan, agar hasil
        // kosong pun tersimpan dan tidak diulang tiap buka.
        meta.placeNameChecked = true
        let location = CLLocation(latitude: lat, longitude: lon)
        let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location)
        guard let placemark = placemarks?.first else { return }
        let parts = [placemark.subLocality, placemark.locality, placemark.administrativeArea]
            .compactMap { $0 }.filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        if !unique.isEmpty {
            meta.placeName = unique.joined(separator: ", ")
        } else if let name = placemark.name {
            meta.placeName = name
        }
    }

    // MARK: Foto (ImageIO)

    private static func mergeImageProperties(fileURL: URL, into meta: inout MediaMetadata) {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return }
        mergeImageProperties(source: source, into: &meta)
    }

    private static func mergeImageProperties(data: Data, into meta: inout MediaMetadata) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
        mergeImageProperties(source: source, into: &meta)
    }

    private static func mergeImageProperties(source: CGImageSource, into meta: inout MediaMetadata) {
        if let uti = CGImageSourceGetType(source) as String?,
           let type = UTType(uti) {
            if type.conforms(to: .heic) || type.conforms(to: .heif) {
                meta.formatName = "HEIF"
            } else if type.conforms(to: .jpeg) {
                meta.formatName = "JPEG"
            } else if type.conforms(to: .png) {
                meta.formatName = "PNG"
            }
        }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return }
        if let width = props[kCGImagePropertyPixelWidth as String] as? NSNumber {
            meta.pixelWidth = width.intValue
        }
        if let height = props[kCGImagePropertyPixelHeight as String] as? NSNumber {
            meta.pixelHeight = height.intValue
        }
        if let orientation = props[kCGImagePropertyOrientation as String] as? NSNumber {
            meta.orientation = orientation.intValue
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            meta.deviceMake = tiff[kCGImagePropertyTIFFMake as String] as? String
            meta.deviceModel = tiff[kCGImagePropertyTIFFModel as String] as? String
            if meta.captureDate == nil {
                meta.captureDate = parseExifDate(
                    tiff[kCGImagePropertyTIFFDateTime as String] as? String, offset: nil)
            }
        }
        if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            meta.lensModel = exif[kCGImagePropertyExifLensModel as String] as? String
            // DateTimeOriginal paling utama, lalu DateTimeDigitized.
            // Keduanya mengalahkan cadangan TIFF DateTime di atas.
            if let original = parseExifDate(
                exif[kCGImagePropertyExifDateTimeOriginal as String] as? String,
                offset: exif["OffsetTimeOriginal"] as? String) {
                meta.captureDate = original
            } else if let digitized = parseExifDate(
                exif[kCGImagePropertyExifDateTimeDigitized as String] as? String,
                offset: exif["OffsetTimeDigitized"] as? String) {
                meta.captureDate = digitized
            }
            if let focal = exif[kCGImagePropertyExifFocalLength as String] as? NSNumber {
                meta.focalLengthMM = focal.doubleValue
            }
            if let focal35 = exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber {
                meta.focalLength35MM = focal35.doubleValue
            }
            if let aperture = exif[kCGImagePropertyExifFNumber as String] as? NSNumber {
                meta.aperture = aperture.doubleValue
            }
            if let isoList = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber],
               let first = isoList.first {
                meta.iso = first.intValue
            }
            if let shutter = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber {
                meta.shutterSeconds = shutter.doubleValue
            }
            if let bias = exif[kCGImagePropertyExifExposureBiasValue as String] as? NSNumber {
                meta.exposureBiasEV = bias.doubleValue
            }
            if let flash = exif[kCGImagePropertyExifFlash as String] as? NSNumber {
                meta.flashFired = (flash.intValue & 1) == 1
            }
            if meta.pixelWidth == nil,
               let width = exif[kCGImagePropertyExifPixelXDimension as String] as? NSNumber {
                meta.pixelWidth = width.intValue
            }
            if meta.pixelHeight == nil,
               let height = exif[kCGImagePropertyExifPixelYDimension as String] as? NSNumber {
                meta.pixelHeight = height.intValue
            }
        }
        if let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any] {
            if let lat = gps[kCGImagePropertyGPSLatitude as String] as? NSNumber {
                let ref = gps[kCGImagePropertyGPSLatitudeRef as String] as? String
                meta.latitude = ref == "S" ? -lat.doubleValue : lat.doubleValue
            }
            if let lon = gps[kCGImagePropertyGPSLongitude as String] as? NSNumber {
                let ref = gps[kCGImagePropertyGPSLongitudeRef as String] as? String
                meta.longitude = ref == "W" ? -lon.doubleValue : lon.doubleValue
            }
        }
    }

    // MARK: Video (AVFoundation)

    private static func mergeVideoProperties(fileURL: URL, into meta: inout MediaMetadata) async {
        await mergeVideoProperties(avAsset: AVURLAsset(url: fileURL), into: &meta)
    }

    private static func mergeVideoProperties(avAsset: AVAsset, into meta: inout MediaMetadata) async {
        if let duration = try? await avAsset.load(.duration) {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 { meta.durationSeconds = seconds }
        }
        if let tracks = try? await avAsset.loadTracks(withMediaType: .video),
           let track = tracks.first {
            if let size = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let applied = size.applying(transform)
                meta.pixelWidth = Int(abs(applied.width).rounded())
                meta.pixelHeight = Int(abs(applied.height).rounded())
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 {
                meta.frameRate = Double(fps)
            }
            if let formats = try? await track.load(.formatDescriptions),
               let first = formats.first {
                let subtype = CMFormatDescriptionGetMediaSubType(first)
                meta.codecName = codecName(forFourCC: subtype)
                if meta.formatName == nil || meta.formatName == "MOV" || meta.formatName == "MP4" {
                    // Badge format video mengikuti codec bila diketahui.
                    if let codec = meta.codecName { meta.formatName = codec }
                }
            }
        }
        // Metadata umum/quicktime: make, model, lokasi, tanggal.
        var allMetadata: [AVMetadataItem] = []
        if let common = try? await avAsset.load(.commonMetadata) {
            allMetadata.append(contentsOf: common)
        }
        if let formats = try? await avAsset.load(.availableMetadataFormats) {
            for format in formats {
                if let items = try? await avAsset.loadMetadata(for: format) {
                    allMetadata.append(contentsOf: items)
                }
            }
        }
        for item in allMetadata {
            let key = item.commonKey?.rawValue ?? (item.key as? String) ?? ""
            let identifier = item.identifier?.rawValue ?? ""
            let isCreationDate = key == AVMetadataKey.commonKeyCreationDate.rawValue
                || identifier.contains("creationdate")
                || identifier.contains("creation_date")
                || key == "creation_time" || identifier.contains("creation_time")
            if isCreationDate, meta.captureDate == nil {
                if let dateValue = try? await item.load(.dateValue),
                   let sane = saneCaptureDate(dateValue) {
                    meta.captureDate = sane
                    continue
                }
                if let text = try? await item.load(.stringValue),
                   let parsed = parseVideoDate(text) {
                    meta.captureDate = parsed
                    continue
                }
            }
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            if key == AVMetadataKey.commonKeyMake.rawValue || identifier.contains("make") {
                if meta.deviceMake == nil { meta.deviceMake = value }
            } else if key == AVMetadataKey.commonKeyModel.rawValue || identifier.contains("model") {
                if meta.deviceModel == nil { meta.deviceModel = value }
            } else if identifier.contains("location") || key == "location" {
                if meta.latitude == nil, let coordinate = parseISO6709(value) {
                    meta.latitude = coordinate.latitude
                    meta.longitude = coordinate.longitude
                }
            }
        }
    }

    private static func codecName(forFourCC code: FourCharCode) -> String? {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff), UInt8(code & 0xff)
        ]
        let text = String(bytes: bytes, encoding: .ascii) ?? ""
        switch text {
        case "hvc1", "hev1", "hvcC": return "HEVC"
        case "avc1", "avcC": return "H.264"
        case "mp4v": return "MPEG-4"
        case "jpeg", "mjpa": return "Motion JPEG"
        case "apcn", "apch": return "ProRes"
        default: return text.isEmpty ? nil : text.uppercased()
        }
    }

    private static func parseISO6709(_ text: String) -> CLLocationCoordinate2D? {
        // Contoh: +00.1234+101.5678+010.000/
        let pattern = #"([+-]\d+\.\d+)([+-]\d+\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let latRange = Range(match.range(at: 1), in: text),
              let lonRange = Range(match.range(at: 2), in: text),
              let lat = Double(text[latRange]),
              let lon = Double(text[lonRange]) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    // MARK: Akses PHAsset susulan

    private static func requestImageData(asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.version = .current
            var resumed = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                if resumed { return }
                resumed = true
                continuation.resume(returning: data)
            }
        }
    }

    private static func requestAVAsset(asset: PHAsset) async -> AVAsset? {
        await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.version = .current
            var resumed = false
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                if resumed { return }
                resumed = true
                continuation.resume(returning: avAsset)
            }
        }
    }
}
