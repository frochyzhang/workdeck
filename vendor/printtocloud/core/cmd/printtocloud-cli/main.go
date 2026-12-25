package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"printtocloud/config"
	"printtocloud/pdfutil"
	"printtocloud/protocol"
	"strings"
)

func outputJSON(v any) {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	_ = enc.Encode(v)
}

func fail(jsonMode bool, err error) {
	if jsonMode {
		outputJSON(map[string]any{"ok": false, "error": err.Error()})
	} else {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
	}
	os.Exit(1)
}

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}

	sub := os.Args[1]
	args := os.Args[2:]

	cfg, err := config.Load()
	if err != nil {
		fmt.Fprintf(os.Stderr, "load config: %v\n", err)
		os.Exit(1)
	}

	switch sub {
	case "config":
		fs := flag.NewFlagSet("config", flag.ExitOnError)
		serverIP := fs.String("server", "", "Server IP")
		port := fs.Int("port", 0, "Server port (default 12600)")
		user := fs.String("user", "", "Username")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		changed := false
		if *serverIP != "" {
			cfg.ServerIP = strings.TrimSpace(*serverIP)
			changed = true
		}
		if *port > 0 {
			cfg.ServerPort = *port
			changed = true
		}
		if *user != "" {
			cfg.Username = strings.TrimSpace(*user)
			changed = true
		}
		if changed {
			if err := config.Save(cfg); err != nil {
				fail(*jsonOut, err)
			}
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true, "config": cfg})
		} else {
			fmt.Printf("Server: %s:%d\nUser:   %s (logged_in=%v)\nConfig: %s\n",
				cfg.ServerIP, cfg.ServerPort, cfg.Username, cfg.LoggedIn, config.SharedConfigFile)
		}

	case "status":
		fs := flag.NewFlagSet("status", flag.ExitOnError)
		serverIP := fs.String("server", cfg.ServerIP, "Server IP")
		port := fs.Int("port", cfg.ServerPort, "Server port")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		client := protocol.NewClient(*serverIP, *port)
		st, err := client.GetFollowMeStatus()
		if err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true, "status": st})
		} else {
			fmt.Printf("Online: %v (flags=0x%x, rights=0x%x)\n", st.Online, st.Flags, st.Rights)
		}

	case "login":
		fs := flag.NewFlagSet("login", flag.ExitOnError)
		serverIP := fs.String("server", cfg.ServerIP, "Server IP")
		port := fs.Int("port", cfg.ServerPort, "Server port")
		user := fs.String("user", cfg.Username, "Username")
		passwd := fs.String("password", "", "Password (optional)")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		if *user == "" && fs.NArg() > 0 {
			*user = fs.Arg(0)
		}
		client := protocol.NewClient(*serverIP, *port)
		if err := client.Authenticate(*user, *passwd); err != nil {
			fail(*jsonOut, err)
		}
		cfg.ServerIP = strings.TrimSpace(*serverIP)
		cfg.ServerPort = *port
		cfg.Username = strings.TrimSpace(*user)
		cfg.Password = *passwd
		cfg.LoggedIn = true
		if err := config.Save(cfg); err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true, "username": cfg.Username, "server": cfg.ServerIP})
		} else {
			fmt.Printf("Login succeeded: %s @ %s:%d\n", cfg.Username, cfg.ServerIP, cfg.ServerPort)
		}

	case "logout":
		fs := flag.NewFlagSet("logout", flag.ExitOnError)
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		cfg.LoggedIn = false
		cfg.Password = ""
		if err := config.Save(cfg); err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true})
		} else {
			fmt.Println("Logged out.")
		}

	case "queue":
		fs := flag.NewFlagSet("queue", flag.ExitOnError)
		user := fs.String("user", cfg.Username, "Username")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		if *user == "" {
			fail(*jsonOut, fmt.Errorf("no username configured; please login first"))
		}
		client := protocol.NewClient(cfg.ServerIP, cfg.ServerPort)
		q, err := client.GetPrintQueue(*user)
		if err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true, "queue": q})
		} else {
			fmt.Printf("User: %s | Balance: %.2f | Jobs: %d\n", q.Username, q.Balance, len(q.Jobs))
			for _, j := range q.Jobs {
				colorStr := "黑白"
				if j.Color == protocol.ColorFull {
					colorStr = "彩色"
				}
				duplexStr := "单面"
				if j.Duplex != 0 {
					duplexStr = "双面"
				}
				fmt.Printf("  [%s] %s | %d页x%d份 | %s | %s | %s | ¥%.2f | %s\n",
					j.JobID, j.DocumentName, j.Pages, j.Copies, colorStr, duplexStr, j.PaperSize, j.Cost, j.StatusText)
			}
		}

	case "delete", "pause", "resume", "bw":
		fs := flag.NewFlagSet(sub, flag.ExitOnError)
		user := fs.String("user", cfg.Username, "Username")
		jobID := fs.String("job", "", "Job ID")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		if *jobID == "" && fs.NArg() > 0 {
			*jobID = fs.Arg(0)
		}
		if *jobID == "" {
			fail(*jsonOut, fmt.Errorf("missing job ID"))
		}
		client := protocol.NewClient(cfg.ServerIP, cfg.ServerPort)
		if err := client.ControlJob(*user, *jobID, protocol.JobActionType(sub)); err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{"ok": true, "action": sub, "job_id": *jobID})
		} else {
			fmt.Printf("Action %s succeeded for job %s\n", sub, *jobID)
		}

	case "print":
		fs := flag.NewFlagSet("print", flag.ExitOnError)
		user := fs.String("user", cfg.Username, "Username")
		title := fs.String("title", "", "Document title")
		copies := fs.Int("copies", 1, "Number of copies")
		color := fs.Bool("color", false, "Color print (default mono)")
		duplex := fs.String("duplex", "none", "Duplex: none, long, short")
		paper := fs.String("paper", "", "Paper size override (A4, A3, Letter, ...)")
		jsonOut := fs.Bool("json", false, "JSON output")
		_ = fs.Parse(args)

		if fs.NArg() < 1 {
			fail(*jsonOut, fmt.Errorf("usage: printtocloud-cli print [flags] <file.pdf>"))
		}
		filePath := fs.Arg(0)
		if _, err := os.Stat(filePath); err != nil {
			fail(*jsonOut, err)
		}
		if *user == "" {
			fail(*jsonOut, fmt.Errorf("not logged in; run login first"))
		}

		pdfPath, cleanup, err := pdfutil.ConvertToPDF(filePath)
		if err != nil {
			fail(*jsonOut, err)
		}
		defer cleanup()

		info := pdfutil.Inspect(pdfPath)
		if *paper != "" {
			info.PaperSize, info.PaperID, info.WidthMM, info.HeightMM = pdfutil.PaperByName(*paper)
		}
		docName := *title
		if docName == "" {
			docName = filepath.Base(filePath)
		}
		colorVal := protocol.ColorMono
		if *color {
			colorVal = protocol.ColorFull
		}
		duplexVal := protocol.DuplexSimplex
		switch strings.ToLower(*duplex) {
		case "long", "two-sided-long-edge", "duplexnotumble":
			duplexVal = protocol.DuplexLong
		case "short", "two-sided-short-edge", "duplextumble":
			duplexVal = protocol.DuplexShort
		}

		client := protocol.NewClient(cfg.ServerIP, cfg.ServerPort)
		jobID, err := client.SubmitPrintJob(protocol.SubmitOptions{
			Username:     *user,
			OSUser:       cfg.OSUser,
			DocumentName: docName,
			PDFPath:      pdfPath,
			Pages:        info.Pages,
			Copies:       *copies,
			Color:        colorVal,
			Duplex:       duplexVal,
			PaperSize:    info.PaperSize,
			PaperID:      info.PaperID,
			WidthMM:      info.WidthMM,
			HeightMM:     info.HeightMM,
			Orientation:  info.Orientation,
			Resolution:   600,
		})
		if err != nil {
			fail(*jsonOut, err)
		}
		if *jsonOut {
			outputJSON(map[string]any{
				"ok":            true,
				"job_id":        jobID,
				"document_name": docName,
				"pages":         info.Pages,
				"copies":        *copies,
				"paper_size":    info.PaperSize,
			})
		} else {
			fmt.Printf("Submitted job %s: %s (%d pages x %d copies, %s)\n",
				jobID, docName, info.Pages, *copies, info.PaperSize)
		}

	default:
		usage()
		os.Exit(2)
	}
}

func usage() {
	fmt.Println(`PrintToCloud CLI for macOS

Usage:
  printtocloud-cli config [--server IP] [--port 12600] [--user NAME] [--json]
  printtocloud-cli status [--server IP] [--port 12600] [--json]
  printtocloud-cli login  [--server IP] --user NAME [--password PWD] [--json]
  printtocloud-cli logout [--json]
  printtocloud-cli queue  [--user NAME] [--json]
  printtocloud-cli print  [--title NAME] [--copies N] [--color] [--duplex none|long|short] [--paper A4] <file.pdf>
  printtocloud-cli delete <job_id>
  printtocloud-cli pause  <job_id>
  printtocloud-cli resume <job_id>
  printtocloud-cli bw     <job_id>`)
}
