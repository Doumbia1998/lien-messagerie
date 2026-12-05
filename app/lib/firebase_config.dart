// Configuration Firebase (valeurs publiques tirées de google-services.json).
// Vide : l'appli fonctionne sans Firebase (notifications seulement quand elle est ouverte ou réduite).
const firebaseApiKey = '';
const firebaseAppId = '';
const firebaseSenderId = '';
const firebaseProjectId = '';

bool get firebaseConfigured => firebaseApiKey.isNotEmpty && firebaseAppId.isNotEmpty;
