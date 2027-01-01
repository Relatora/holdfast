// Command server is the Holdfast backend: a hazard event relay plus a host
// for region map files.
//
// Configuration (environment variables):
//
//	PORT          listen port (default 8787)
//	REGIONS_DIR   directory with <id>.pmtiles and <id>.pois.json (default ../regions)
//	DATABASE_URL  PostgreSQL+PostGIS connection string; in-memory store when unset
//
//	SITE_DIR      the website with the app in the browser, as tool/build_web.sh
//	              makes them (default ../site/dist, when it has the app in it)
//
// On-demand region preparation (see prepare.go):
//
//	CATALOG            the app's region catalog (default ../assets/regions/catalog.json)
//	TOOLS_DIR          the repo's tool/ directory (default ../tool)
//	PYTHON             Python interpreter for the tools (default python)
//	PREPARE_MAX_BYTES  largest region built on demand (default 8 GB)
//	REFRESH_DAYS       rebuild hosted regions older than this many days from
//	                   fresh data (default 30; 0 turns automatic refresh off)
//
// The newest Protomaps planet build is looked up twice a day and listed in
// index.json (see planet.go). PLANET_BUILDS=off leaves it out.
//
// Earthquakes of magnitude 4.5 and up come from the U.S. Geological Survey's
// public feed every five minutes (see quakes.go). QUAKES=off leaves them out.
//
// Wildfires come from Natural Resources Canada and the U.S. National
// Interagency Fire Center every half hour (see fires.go). FIRES=off leaves
// them out.
//
// The picture of the whole world for the command centre is put together from
// public sources (see world.go). WORLD=off leaves it out.
// The eruptions in it go to phones as official reports too (see
// eruptions.go), unless ERUPTIONS=off.
//
// Countries that drop off the internet are worked out from the RIPE NCC's
// routing data (see outages.go and outage_feed.go): about 120 MB of memory,
// 220 MB of downloads to start and 315 MB a day. OUTAGES=off leaves them out;
// OUTAGES_DIR is where the tables are kept (default build/outages beside
// REGIONS_DIR).
//
// Drivers who agree to it share how fast each stretch of road was, and get
// where it is slow (see speeds.go). It stays in memory, for 15 minutes.
// SPEED_DRIVERS is how many different people it takes (default 2). Behind a
// proxy CALLER_HEADER has to name the header it writes the caller's address
// in, such as CF-Connecting-IP. SPEEDS=off leaves it out.
//
// What people say is wrong with somebody's report is kept in COMPLAINTS_FILE
// (default .complaints/complaints.jsonl in REGIONS_DIR; see complaints.go).
// "server complaints" prints it and stops. COMPLAINTS=off takes none.
//
// Roadworks and closed roads come from the agencies that publish them freely
// (see roadworks.go). ROADWORKS=off leaves them out.
//
// Offline maps for any area are prepared on demand from Geofabrik's country
// files (see areas.go), which are kept in COUNTRY_FILES_DIR (default .osm in
// REGIONS_DIR, at most 10 GB). AREA_WORKERS is how many processor cores that
// may use (default 2), and the server then tries to stay under 2 GB of memory
// unless GOMEMLIMIT says otherwise. AREAS=off leaves it out.
package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime/debug"
	"strconv"
	"syscall"
	"time"
)

func main() {
	port := envOr("PORT", "8787")
	regionsDir := envOr("REGIONS_DIR", "../regions")
	complaintsFile := envOr("COMPLAINTS_FILE", filepath.Join(regionsDir, ".complaints", "complaints.jsonl"))
	if len(os.Args) > 1 {
		if os.Args[1] != "complaints" {
			log.Fatalf("unknown command %q: there is only \"complaints\"", os.Args[1])
		}
		if err := printComplaints(os.Stdout, complaintsFile); err != nil {
			log.Fatalf("complaints: %v", err)
		}
		return
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	var store Store
	if url := os.Getenv("DATABASE_URL"); url != "" {
		pg, err := NewPostgresStore(ctx, url)
		if err != nil {
			log.Fatalf("postgres: %v", err)
		}
		defer pg.Close()
		store = pg
		log.Print("using PostgreSQL store")
	} else {
		store = NewMemoryStore()
		log.Print("using in-memory store (set DATABASE_URL for PostgreSQL)")
	}

	server := &Server{store: store, regionsDir: regionsDir, callerHeader: os.Getenv("CALLER_HEADER")}
	if os.Getenv("SPEEDS") != "off" {
		drivers, err := strconv.Atoi(envOr("SPEED_DRIVERS", strconv.Itoa(speedDrivers)))
		if err != nil || drivers < 1 {
			log.Fatalf("SPEED_DRIVERS must be 1 or more")
		}
		server.speeds = NewSpeeds(drivers)
		go server.speeds.Run(ctx.Done())
	}
	if os.Getenv("COMPLAINTS") != "off" {
		complaints, err := NewComplaints(complaintsFile)
		if err != nil {
			// Maps and warnings matter more. Phones keep theirs and try again.
			log.Printf("taking no complaints: %v", err)
		}
		server.complaints = complaints
	}
	if dir := envOr("SITE_DIR", "../site/dist"); os.Getenv("SITE_DIR") != "" || fileExists(filepath.Join(dir, "app", "index.html")) {
		server.siteDir = dir
		server.relays = newRelay()
		log.Printf("the website is at /, and the app in the browser at /app/")
	}
	if os.Getenv("ROADWORKS") != "off" {
		server.roadworks = NewRoadWorks(roadFeeds())
		go server.roadworks.Run(ctx)
	}
	if os.Getenv("PLANET_BUILDS") != "off" {
		server.planet = NewPlanetSource(ctx, planetBuildsURL, 12*time.Hour)
	}
	if os.Getenv("QUAKES") != "off" {
		go NewQuakeFeed(quakesURL, store).Run(ctx, 5*time.Minute)
	}
	if os.Getenv("FIRES") != "off" {
		go NewCanadianFireFeed(nrcanFiresURL, store).Run(ctx, 30*time.Minute)
		go NewAmericanFireFeed(nifcFiresURL, store).Run(ctx, 30*time.Minute)
	}
	if os.Getenv("WORLD") != "off" {
		var outages *OutageFeed
		if os.Getenv("OUTAGES") != "off" {
			// Routing tables and what is usual, about 250 MB. Safe to delete.
			outages = NewOutageFeed(envOr("OUTAGES_DIR", filepath.Join(filepath.Dir(filepath.Clean(regionsDir)), "build", "outages")))
			go outages.Run(ctx)
		}
		var eruptions *EruptionFeed
		if os.Getenv("ERUPTIONS") != "off" {
			eruptions = NewEruptionFeed(store)
		}
		server.world = NewWorld(outages, eruptions)
		server.world.Run(ctx)
	}
	var countries *GeofabrikBuilder
	if os.Getenv("AREAS") != "off" && server.planet != nil {
		workers, err := strconv.Atoi(envOr("AREA_WORKERS", "2"))
		if err != nil || workers < 1 {
			log.Fatalf("AREA_WORKERS must be 1 or more")
		}
		// A large country file would otherwise let the heap grow to twice what
		// is needed.
		if os.Getenv("GOMEMLIMIT") == "" {
			debug.SetMemoryLimit(2 << 30)
		}
		dir := filepath.Join(regionsDir, "squares")
		if err := os.MkdirAll(dir, 0o755); err != nil {
			log.Fatalf("areas: %v", err)
		}
		countries = &GeofabrikBuilder{
			Dir:       dir,
			Countries: newCountryFiles(envOr("COUNTRY_FILES_DIR", filepath.Join(regionsDir, ".osm"))),
			Planet:    server.planet.URL,
			Python:    envOr("PYTHON", "python"),
			ToolsDir:  envOr("TOOLS_DIR", "../tool"),
			Workers:   workers,
		}
		server.areas = NewAreas(ctx, dir, countries)
	}
	catalogPath := envOr("CATALOG", "../assets/regions/catalog.json")
	if catalog, err := LoadCatalog(catalogPath); err != nil {
		log.Printf("on-demand region preparation off: %v", err)
	} else {
		maxBytes, err := strconv.ParseInt(envOr("PREPARE_MAX_BYTES", "8000000000"), 10, 64)
		if err != nil {
			log.Fatalf("PREPARE_MAX_BYTES: %v", err)
		}
		builder := ToolBuilder{
			Python:   envOr("PYTHON", "python"),
			ToolsDir: envOr("TOOLS_DIR", "../tool"),
			OutDir:   regionsDir,
			Cells:    os.Getenv("OPENCELLID_TOKEN") != "",
		}
		if countries != nil {
			builder.Streets = countries.BuildCity
			builder.Addresses, builder.Businesses = countries.CityAddresses, countries.CityBusinesses
			builder.Country = countries.BuildCountry
		}
		if !builder.Cells {
			log.Printf("offline tower positioning off: set OPENCELLID_TOKEN (free at opencellid.org)")
		}
		server.preparer = NewPreparer(ctx, regionsDir, catalog, builder, maxBytes)
		log.Printf("preparing regions up to %d MB on demand", maxBytes/1e6)

		days, err := strconv.Atoi(envOr("REFRESH_DAYS", "30"))
		if err != nil || days < 0 {
			log.Fatalf("REFRESH_DAYS must be a whole number of days, 0 or more")
		}
		if days > 0 {
			go server.preparer.AutoRefresh(ctx, time.Duration(days)*24*time.Hour, time.Hour)
			log.Printf("refreshing hosted regions older than %d days", days)
		}
	}

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           logRequests(server.Routes()),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		srv.Shutdown(shutdown)
	}()

	log.Printf("Holdfast server on http://localhost:%s (regions from %s)", port, regionsDir)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}

func fileExists(name string) bool {
	_, err := os.Stat(name)
	return err == nil
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

// logRequests logs API calls but not the hundreds of tile range requests a
// single map pan produces.
func logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		if r.Header.Get("Range") == "" {
			log.Printf("%s %s (%s)", r.Method, r.URL.Path, time.Since(start).Round(time.Millisecond))
		}
	})
}
