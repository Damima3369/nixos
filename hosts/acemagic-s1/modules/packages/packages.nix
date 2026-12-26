{ pkgs, pkgs-unstable, ... }:
{
  imports = [
    ./ssh.nix
    ./fish.nix
    ./doublecmd/doublecmd.nix
    ./obs.nix
    ./cryptography/veracrypt.nix
    ./cryptography/gnupg.nix
    ./diskpartition.nix
    ./fonts.nix
    ./shell.nix
    ./virtualization.nix
    ./kde.nix
    ./appimage.nix
    ./nix-ld.nix
    ./throne.nix
    ./games.nix
    ./nvim.nix
    ./avahi.nix
  ];

  environment.systemPackages =
    let
      stable = with pkgs; [
        # --- Системные утилиты и Терминал ---
        git
        wget
        mc
        tree
        fastfetch
        htop
        btop
        screen
        busybox
        p7zip
        rar
        unrar
        f3
        aria2
        fsearch

        # --- Разработка и Скрипты ---
        vscode
        python314
        #pipx

        # --- Офис, Заметки и Обучение ---
        libreoffice
        obsidian
        klavaro
        qalculate-qt

        # --- Мультимедиа (Аудио / Видео) ---
        mpv
        vlc
        ffmpeg-full
        qpwgraph
        yt-dlp
        ytfzf
        murglar
        animurglar

        # --- Интернет и Мессенджеры ---
        google-chrome
        discord
        thunderbird
        wechat

        # --- Интеграция, Виртуализация и Смартфоны ---
        scrcpy
        android-tools
      ];

      unstable = with pkgs-unstable; [
        ayugram-desktop
      ];
    in
    stable ++ unstable;
}
