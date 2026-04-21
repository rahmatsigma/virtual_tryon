import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'dart:math' as math;

// Inisialisasi daftar kamera global
List<CameraDescription> cameras = [];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  cameras = await availableCameras();
  runApp(const VirtualTryOnApp());
}

class VirtualTryOnApp extends StatelessWidget {
  const VirtualTryOnApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Virtual Try-On Kacamata',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const TryOnScreen(),
    );
  }
}

class TryOnScreen extends StatefulWidget {
  const TryOnScreen({Key? key}) : super(key: key);

  @override
  State<TryOnScreen> createState() => _TryOnScreenState();
}

class _TryOnScreenState extends State<TryOnScreen> {
  CameraController? _cameraController;
  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      performanceMode: FaceDetectorMode.fast, // Gunakan fast untuk real-time
    ),
  );
  
  bool _isDetecting = false;
  Face? _detectedFace;
  Size? _cameraImageSize;

  @override
  void initState() {
    super.initState();
    _initializeCamera();
  }

  void _initializeCamera() async {
    // Cari kamera depan (Selfie)
    final frontCamera = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.front,
      orElse: () => cameras.first,
    );

    _cameraController = CameraController(
      frontCamera,
      ResolutionPreset.high,
      enableAudio: false,
    );

    await _cameraController?.initialize();
    if (!mounted) return;

    // Mulai membaca frame dari kamera secara terus menerus
    _cameraController?.startImageStream((CameraImage image) {
      if (_isDetecting) return;
      _isDetecting = true;
      _processCameraImage(image);
    });

    setState(() {});
  }

  Future<void> _processCameraImage(CameraImage image) async {
    try {
      final inputImage = _inputImageFromCameraImage(image);
      if (inputImage == null) return;

      final faces = await _faceDetector.processImage(inputImage);

      setState(() {
        if (faces.isNotEmpty) {
          _detectedFace = faces.first; // Fokus pada wajah pertama
          _cameraImageSize = Size(image.width.toDouble(), image.height.toDouble());
        } else {
          _detectedFace = null;
        }
      });
    } catch (e) {
      debugPrint("Error deteksi wajah: $e");
    } finally {
      _isDetecting = false;
    }
  }

  // Fungsi utilitas bawaan Google ML Kit untuk konversi CameraImage ke InputImage
  InputImage? _inputImageFromCameraImage(CameraImage image) {
    final camera = _cameraController!.description;
    final sensorOrientation = camera.sensorOrientation;
    final InputImageRotation? rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    if (rotation == null) return null;

    final InputImageFormat? format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null || (format != InputImageFormat.nv21 && format != InputImageFormat.bgra8888)) return null;

    if (image.planes.isEmpty) return null;

    return InputImage.fromBytes(
      bytes: image.planes[0].bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final size = MediaQuery.of(context).size;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Layer Bawah: Preview Kamera
          CameraPreview(_cameraController!),

          // 2. Layer Atas: Overlay Kacamata
          if (_detectedFace != null && _cameraImageSize != null)
            _buildGlassesOverlay(size),
        ],
      ),
    );
  }

  Widget _buildGlassesOverlay(Size screenSize) {
    // Ambil koordinat mata kiri dan kanan dari ML Kit
    final leftEye = _detectedFace!.landmarks[FaceLandmarkType.rightEye]?.position; // Perhatikan mirror kamera depan
    final rightEye = _detectedFace!.landmarks[FaceLandmarkType.leftEye]?.position;

    if (leftEye == null || rightEye == null) return const SizedBox.shrink();

    // 1. Hitung Skala (Translasi koordinat ML Kit ke koordinat Layar HP)
    // Kamera depan biasanya di-mirror dan rasio aspectnya berbeda dengan layar
    double scaleX = screenSize.width / _cameraImageSize!.height; 
    double scaleY = screenSize.height / _cameraImageSize!.width;

    // Koordinat yang sudah disesuaikan dengan layar
    double leftEyeX = screenSize.width - (leftEye.y * scaleX); // Di-mirror
    double leftEyeY = leftEye.x * scaleY;
    
    double rightEyeX = screenSize.width - (rightEye.y * scaleX); // Di-mirror
    double rightEyeY = rightEye.x * scaleY;

    // 2. Hitung Titik Tengah (Posisi hidung/antara dua mata)
    double midX = (leftEyeX + rightEyeX) / 2;
    double midY = (leftEyeY + rightEyeY) / 2;

    // 3. Hitung Lebar Kacamata (Jarak antara dua mata dikali faktor pengali)
    double eyeDistance = math.sqrt(math.pow(rightEyeX - leftEyeX, 2) + math.pow(rightEyeY - leftEyeY, 2));
    double glassesWidth = eyeDistance * 2.2; // Faktor 2.2 disesuaikan agar pas menutupi mata

    // 4. Hitung Sudut Kemiringan (Rotasi Kepala)
    double angle = math.atan2(rightEyeY - leftEyeY, rightEyeX - leftEyeX);

    return Positioned(
      left: midX - (glassesWidth / 2),
      top: midY - (glassesWidth / 4), // Asumsi tinggi kacamata setengah dari lebarnya
      child: Transform.rotate(
        angle: angle,
        child: Image.asset(
          'assets/glasses.png',
          width: glassesWidth,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}