// Included inside awtrix::tc002::voice. Access stays with the named app and
// its current opaque WAV. Berry never receives plaintext audio or pairing keys.
int VoiceScripting::nSmoke(bvm* vm) {
  auto& instance = self(vm);
  auto& link = instance.smoke_;
  if (caller() != "smokeOS" || !be_isstring(vm,1)) be_return_nil(vm);
  const auto now = instance.services_.clock();
  const auto op = bytes(vm,1);
  std::string out;
  if (op == "init") {
    link = std::make_unique<smokeos::Link>(be_tobool(vm,2));
    out = "OK";
  } else if (!link) {
    be_return_nil(vm);
  } else if (op == "packet" && be_isstring(vm,2)) {
    auto data = bytes(vm,2);
    if (data.size() > 364 || data.size()%2) be_return_nil(vm);
    std::string wire;
    for (size_t i=0; i<data.size(); i+=2) {
      unsigned char byte = 0;
      for (int j=0; j<2; ++j) {
        char v = data[i+j];
        if (v >= 'a' && v <= 'f') v -= 32;
        if (v >= '0' && v <= '9') byte = byte*16+v-'0';
        else if (v >= 'A' && v <= 'F') byte = byte*16+v-'A'+10;
        else be_return_nil(vm);
      }
      wire += static_cast<char>(byte);
    }
    std::string secret;
    if (wire.size() == 18 && wire[0] == '?' && (wire[1] == 'M' || wire[1] == 'W')) {
      const char* path = wire[1] == 'M' ? "/data/smokeOS/mac.key" : "/data/smokeOS/windows.key";
      std::ifstream file(path, std::ios::binary);
      secret.resize(32);
      if (!file.read(secret.data(),32) || file.peek() != EOF) be_return_nil(vm);
    }
    link->receive(wire,secret,now);
    if (!secret.empty()) OPENSSL_cleanse(secret.data(),secret.size());
  } else if (op == "next") out = smokeos::hex(link->next(now));
  else if (op == "event") out = link->event();
  else if (op == "cancel") link->cancel();
  else if (op == "ready") {
    if (auto role = link->ready(now)) out += role;
  } else if (op == "clip" && be_isint(vm,2)) {
    auto clip = instance.clips_.find(caller(),static_cast<ClipId>(be_toint(vm,2)));
    if (clip && clip->ready && clip->kind == ClipKind::Wav && clip->bytes <= 641004 &&
        instance.services_.visible(caller())) {
      std::ifstream file(clip->path,std::ios::binary);
      std::string wav(clip->bytes,0);
      if (file.read(wav.data(),wav.size()) && link->start(std::move(wav),now)) out = "OK";
    }
  }
  be_pushnstring(vm,out.data(),out.size());
  be_return(vm);
}
