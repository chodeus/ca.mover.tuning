<?PHP
// No #!/usr/bin/php line here: php-fpm prints it as text into a page that includes this file unbuffered
/* Copyright 2005-2023, Lime Technology
 * Copyright 2012-2023, Bergware International.
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License version 2,
 * as published by the Free Software Foundation.
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 */
?>
<?PHP
#---------------------------------------------------------------------------------------------------------------------
#This section was adapted from "Wrapper.php" and includes an adapted "parse_plugin_cfg()" function.
$docroot = $docroot ?? $_SERVER['DOCUMENT_ROOT'] ?? '';
$docroot = $docroot === '' ? '/usr/local/emhttp' : $docroot;
/** The share page's settings: each key of default.cfg, empty (Use global) unless the share file saved it. */
function parse_share_cfg($plugin, $shareName, $sections = false, $scanner = INI_SCANNER_NORMAL)
{
    global $docroot;
    $ram = "$docroot/plugins/$plugin/default.cfg";
    $rom = "/boot/config/plugins/$plugin/shareOverrideConfig/$shareName.cfg";
    $cfg = file_exists($ram) === true ? parse_ini_file($ram, $sections, $scanner) : [];
    // a setting the share file has not saved is Use global (empty), as age_mover reads it, not the shipped default
    $cfg = is_array($cfg) === true ? array_fill_keys(array_keys($cfg), '') : [];
    $share = file_exists($rom) === true ? parse_ini_file($rom, $sections, $scanner) : [];
    return $share === false ? $cfg : array_replace_recursive($cfg, $share);
}
/** A share override's own Synchronize, read by cfg.sh's cfg_read rules: '' when the override is off or follows the global one */
function mt_override_sync($overrideFile)
{
    $space = " \t\n\r\x0B\x0C";
    $raw = [];
    $file = @file($overrideFile, FILE_IGNORE_NEW_LINES);
    foreach ($file === false ? [] : $file as $line) {
        $pair = explode('=', $line, 2);
        $raw[trim(preg_replace('/^\xEF\xBB\xBF/', '', $pair[0]), $space)] = $pair[1] ?? '';
    }
    $read = function ($key) use ($raw, $space) {
        $value = trim($raw[$key] ?? '', $space);
        $value = substr($value, -1) === '"' ? substr($value, 0, -1) : $value;
        $value = substr($value, 0, 1) === '"' ? substr($value, 1) : $value;
        return trim($value, $space) === '' ? '' : $value;
    };
    return $read('moverOverride') === 'yes' ? $read('synchronizeCache') : '';
}
#---------------------------------------------------------------------------------------------------------------------
/** Whether a share name from the request names an existing share; rejects anything that could be a path */
function mt_share_exists($shareName)
{
    if (is_string($shareName) === false || $shareName === '' || $shareName[0] === '.' || strpbrk($shareName, "/\\\0") !== false) {
        return false;
    }
    return is_file("/boot/config/shares/$shareName.cfg");
}
/** The pid a pid file names, read as cfg.sh reads one: its first line's digits */
function mt_pid_in($pidFile)
{
    return preg_replace('/[^0-9]/', '', explode("\n", (string)@file_get_contents($pidFile), 2)[0]);
}
/** The arguments of live process $pid; [] when none */
function mt_pid_args($pid)
{
    $args = $pid === '' ? '' : (string)@file_get_contents("/proc/$pid/cmdline");
    return $args === '' ? [] : explode("\0", $args);
}
/** Whether the hold names a live with_scripts: cfg.sh scriptsHolder's rule, less its parent exception (it never runs mover.php) */
function mt_scripts_held()
{
    return preg_grep('#(^|/)with_scripts\z#', mt_pid_args(mt_pid_in('/var/run/mover.with_scripts.pid'))) !== [];
}
/** The pid of the live mover the pid file names, by cfg.sh's isMoverPid rule; '' for none or a stale file */
function mt_mover_pid()
{
    $pid = mt_pid_in('/var/run/mover.pid');
    return preg_grep('#^(.*/)?(age_|share_)?mover(\.old)?\z#', mt_pid_args($pid)) !== [] ? $pid : '';
}
/** Whether the pid file names Unraid's own live mover: a live mover run from outside the plugin's folder */
function mt_unraid_run()
{
    $args = mt_pid_args(mt_mover_pid());
    return $args !== [] && preg_grep('#/ca\.mover\.tuning/#', $args) === [];
}
/** Whether a move runs: the pid file names a live mover, or with_scripts holds the moves between its steps */
function mt_move_running()
{
    return mt_mover_pid() !== '' || mt_scripts_held() === true;
}
?>