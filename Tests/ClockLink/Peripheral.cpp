// A pipe instead of GATT. Uses throwaway test identities and synthetic PCM.
#include "../../Firmware/SmokeLink.h"
#include <iostream>
using namespace smokeos;

Bytes decode(const Bytes& hex) {
  Bytes out;
  for (size_t i=0; i<hex.size(); i+=2) out += static_cast<char>(std::stoi(hex.substr(i,2),nullptr,16));
  return out;
}

int main(int argc, char**) {
  Link clock(argc == 1);
  int64_t now = 0;
  Bytes wav = decode("52494646240C000057415645666D74201000000001000100803E0000007D00000200100064617461000C0000");
  wav.append(3072,'x');
  Bytes line;
  while (std::getline(std::cin,line)) {
    if (line == "start" || line == "5s" || line == "20s") {
      Bytes sample = wav;
      if (line != "start") {
        const int n = (line == "5s" ? 5 : 20)*32000;
        sample.resize(44+n,'x');
        for (int i=0;i<4;++i) {
          sample[4+i] = static_cast<char>((36+n)>>(8*i));
          sample[40+i] = static_cast<char>(n>>(8*i));
        }
      }
      std::cout << (clock.start(std::move(sample),now) ? "ok " : "blocked ");
    }
    else if (line == "ready") std::cout << (clock.ready(now) ? clock.ready(now) : '-') << ' ';
    else if (line == "event") std::cout << clock.event();
    else if (line[0] == '+') now += std::stoi(line);
    else {
      auto packet = decode(line);
      clock.receive(packet, Bytes(32,packet.at(1)=='M' ? 1 : 2),now);
    }
    for (;;) {
      auto packet = clock.next(now);
      if (packet.empty()) break;
      std::cout << hex(packet) << ' ';
    }
    std::cout << std::endl;
  }
}
