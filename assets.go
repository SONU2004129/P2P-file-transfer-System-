package main

import "embed"

//go:embed templates/* static/*
var embeddedAssets embed.FS
