#!/usr/bin/env perl
# Reads a shell command line on stdin and prints every simple command in it, one
# per line, with the words separated by \x1f. Quotes are removed, continued lines
# are joined, heredoc bodies and comments are left out. Commands inside $(...),
# backticks, loops, `bash -c "..."` and heredocs fed to a shell are printed too.
# Wrappers such as time, env and timeout are stripped. It reads, it never runs.
use strict;
use warnings;

my $SEP   = "\x1f";
my $SHELL = qr{^(?:bash|sh|zsh|dash|eval)$};
local $/;
my $input = <STDIN>;
parse(defined $input ? $input : '', 0);

sub parse {
  my ($s, $depth) = @_;
  return if $depth > 8;
  $s =~ s/\\\r?\n//g;
  pos($s) = 0;
  commands(\$s, '', $depth);
}

# Reads commands up to an unquoted $end, or to the end of the text.
sub commands {
  my ($s, $end, $depth) = @_;
  my (@words, $word, @heredocs, $skip_next);
  my $end_word = sub {
    if (defined $word) { $skip_next ? ($skip_next = 0) : push @words, $word; }
    undef $word;
  };
  my $end_command = sub {
    $end_word->();
    emit([@words], $depth) if @words;
    $_->{cmd} ||= [@words] for @heredocs;
    @words = (); $skip_next = 0;
  };

  while (pos($$s) < length $$s) {
    if ($end ne '' && $$s =~ /\G\Q$end\E/gc) { $end_command->(); return; }
    if ($$s =~ /\G[ \t\r]+/gc) { $end_word->(); next; }
    if (!defined $word && $$s =~ /\G#[^\n]*/gc) { next; }
    if ($$s =~ /\G\n/gc) {
      $end_command->();
      for my $h (@heredocs) {
        my $body = '';
        while ($$s =~ /\G([^\n]*)(\n|\z)/gc) {
          my ($line, $nl) = ($1, $2);
          (my $bare = $line) =~ s/^\t+// if $h->{tabs};
          $bare = $line unless $h->{tabs};
          last if $bare eq $h->{tag};
          $body .= "$line\n";
          last if $nl eq '';
        }
        my @c = strip(@{ $h->{cmd} || [] });
        parse($body, $depth + 1) if @c && $c[0] =~ $SHELL;
      }
      @heredocs = ();
      next;
    }
    if ($$s =~ /\G<<</gc) { $end_word->(); $skip_next = 1; next; }
    if ($$s =~ /\G<<(-?)[ \t]*/gc) {
      my $tabs = $1; $end_word->();
      my $tag = '';
      while (1) {
        if ($$s =~ /\G'([^']*)'/gc || $$s =~ /\G"([^"]*)"/gc || $$s =~ /\G\\(.)/gc || $$s =~ /\G([^\s;&|<>()'"\\]+)/gc) { $tag .= $1; }
        else { last; }
      }
      push @heredocs, { tag => $tag, tabs => $tabs };
      next;
    }
    if ($$s =~ /\G[<>]\(/gc) { commands($s, ')', $depth); $word = '' unless defined $word; next; }
    if ($$s =~ /\G(?:&>>?|[<>]+[&|]?)/gc) {
      undef $word if defined $word && $word =~ /^\d+$/;
      $end_word->(); $skip_next = 1; next;
    }
    if ($$s =~ /\G[;&|()]/gc) { $end_command->(); next; }
    $word = '' unless defined $word;
    if    ($$s =~ /\G\$?'((?:[^'])*)'/gc) { $word .= $1; }
    elsif ($$s =~ /\G\$?"/gc)             { $word .= quoted($s, $depth); }
    elsif ($$s =~ /\G\\(.)/gcs)           { $word .= $1; }
    else                                  { $word .= dollar($s, $depth) // next_char($s); }
  }
  $end_command->();
}

sub quoted {
  my ($s, $depth) = @_;
  my $out = '';
  while (pos($$s) < length $$s) {
    last if $$s =~ /\G"/gc;
    if ($$s =~ /\G\\(["\\\$`])/gc) { $out .= $1; next; }
    $out .= dollar($s, $depth) // next_char($s);
  }
  return $out;
}

# $(...), `...` and ${...}. Returns the text as written, or undef.
sub dollar {
  my ($s, $depth) = @_;
  my $from = pos($$s);
  if    ($$s =~ /\G\$\(/gc)      { commands($s, ')', $depth); }
  elsif ($$s =~ /\G`([^`]*)`/gc) { my $p = pos($$s); parse($1, $depth + 1); pos($$s) = $p; }
  elsif ($$s =~ /\G\$\{[^}]*\}/gc) { }
  else  { return undef; }
  return substr($$s, $from, pos($$s) - $from);
}

sub next_char { my ($s) = @_; $$s =~ /\G(.)/gcs; return $1; }

# Drops reserved words, VAR=value and wrapper commands in front of a command.
sub strip {
  my @w = @_;
  my $repo;
  while (@w) {
    if ($w[0] =~ /^(?:if|then|else|elif|do|while|until|!|\{|\})$/) { shift @w; }
    elsif ($w[0] =~ /^GH_REPO=(.+)/s) { $repo = $1; shift @w; }
    elsif ($w[0] =~ /^[A-Za-z_]\w*\+?=/) { shift @w; }
    elsif ($w[0] =~ m{^(?:.*/)?(time|command|builtin|exec|nohup|env|sudo|timeout|gtimeout|nice|xargs|caffeinate)$}) {
      my $wrapper = $1; shift @w;
      while (@w && $w[0] =~ /^-/) { shift @w; }
      shift @w if @w && $wrapper =~ /timeout/;
    }
    else { last; }
  }
  if (@w) { $w[0] =~ s{^.*/}{}; push @w, '-R', $repo if $w[0] eq 'gh' && defined $repo; }
  return @w;
}

sub emit {
  my ($words, $depth) = @_;
  my @w = strip(@$words);
  return unless @w;
  if ($w[0] eq 'eval') { parse(join(' ', @w[1 .. $#w]), $depth + 1); return; }
  if ($w[0] =~ $SHELL) {
    for my $i (1 .. $#w - 1) {
      if ($w[$i] =~ /^-\w*c$/) { parse($w[$i + 1], $depth + 1); last; }
    }
  }
  s/[\n\x1f]/ /g for @w;
  print join($SEP, @w), "\n";
}
