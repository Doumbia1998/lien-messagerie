/// Montage vidéo, enregistrement dans la galerie et fichiers temporaires pour l'éditeur de Story.
/// Android : Media3 Transformer (code natif, voir StoryMedia.kt). Version web (iPhone) : canvas +
/// MediaRecorder du navigateur. Ailleurs : pas de montage (la vidéo d'origine est gardée).
library;

export 'story_media/story_media_io.dart' if (dart.library.js_interop) 'story_media/story_media_web.dart';
