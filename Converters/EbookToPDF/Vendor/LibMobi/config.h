/** @file src/config.h
 *
 * Copyright (c) 2014 Bartek Fabiszewski
 * http://www.fabiszewski.net
 *
 * This file is part of libmobi.
 * Licensed under LGPL, either version 3, or any later.
 * See <http://www.gnu.org/licenses/>
 */

#ifndef mobi_config_h
#define mobi_config_h

/* File Converter: the settings that ./configure would write. Encryption is left out. */
#define USE_XMLWRITER 1
#define USE_MINIZ 1
#define HAVE_STRDUP 1
#define HAVE_UNISTD_H 1
#define PACKAGE_VERSION "0.12"

#ifdef HAVE_CONFIG_H
#include "../config.h"
#endif

#endif
