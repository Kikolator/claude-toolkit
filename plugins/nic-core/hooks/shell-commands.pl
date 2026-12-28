#!/usr/bin/env perl
# Reads a shell command line on stdin and prints every simple command in it, one
# per line, with the words separated by \x1f. Quotes are removed, continued lines
# are joined, heredoc bodies and comments are left out. Commands inside $(...),
# backticks, loops, `bash -c "..."` and heredocs fed to a shell are printed too.
# A subshell is wrapped in a line "(" and a line ")", because a cd in it ends there.
# Wrappers such as time, env and timeout are stripped. Variables with a certain
# value come first, as a line "=" followed by NAME=value words. It reads, it never
# runs.
use strict;
use warnings;

my $SEP   = "\x1f";
my $SHELL = qr{^(?:bash|sh|zsh|dash|eval)$};
local $/;
my $input = <STDIN>;
$input = '' unless defined $input;
variables($input);
parse($input, 0);

# Only what can't go wrong: plain values set at the very start of the command, for
# names that are nowhere else in it except as $NAME or ${NAME}.
sub variables {
  my ($s) = @_;
  my %known = defined $ENV{HOME} && $ENV{HOME} =~ m{^/[^\n\x1f]*$} ? (HOME => $ENV{HOME}) : ();
  while ($s =~ /\G\s*(?:export[ \t]+)?([A-Za-z_]\w*)=(?:"([^"`\\\n]*)"|'([^'\$\n]*)'|([\w.\/:\@%+,~\$\{\}-]*))(?=[ \t]*(?:;|\n|&&)|[ \t]+[A-Za-z_]\w*=)[ \t]*(?:;|\n|&&)?/gc) {
    my ($name, $value, $bare) = ($1, $2 // $3 // $4, defined $4);
    $value =~ s{^~(?=/|$)}{$known{HOME} // '~'}e if $bare;
    $value =~ s/\$(?:\{(\w+)\}|(\w+))/$known{$1 \/\/ $2} \/\/ '$'/ge;
    delete $known{$name};
    $known{$name} = $value if length $value && $value !~ /\$/;
  }
  for my $name (keys %known) {
    (my $rest = $s) =~ s/\$(?:\{$name\}|$name\b)//g;
    my $mentions = () = $rest =~ /\b$name\b/g;
    delete $known{$name} if $mentions > ($name eq 'HOME' ? 0 : 1);
  }
  print join($SEP, '=', map { "$_=$known{$_}" } sort keys %known), "\n" if %known;
}

sub parse {
  my ($s, $depth) = @_;
  return if $depth > 8;
  pos($s) = 0;
  commands(\$s, '', $depth);
}

# Reads commands up to an unquoted $end, or to the end of the text.
sub commands {
  my ($s, $end, $depth) = @_;
  my (@words, $word, @heredocs, $skip_next);
  my ($cases, $piped, $piped_shell) = (0, 0, 0);
  my $end_word = sub {
    if (defined $word) { $skip_next ? ($skip_next = 0) : push @words, $word; }
    undef $word;
  };
  my $end_command = sub {
    $end_word->();
    if (@words) {
      emit([@words], $depth);
      $cases++ if $words[0] eq 'case';
      $cases-- if $words[0] eq 'esac' && $cases;
      my @c = strip(@words);
      $piped_shell = 1 if $piped && @c && $c[0] =~ $SHELL;
    }
    $piped = 0;
    $_->{cmd} ||= [@words] for @heredocs;
    @words = (); $skip_next = 0;
  };

  while (pos($$s) < length $$s) {
    if ($$s =~ /\G\\\r?\n/gc) { next; }
    # In a case statement this closes a pattern, not the subshell.
    if ($$s =~ /\G(?=\))/gc && ($cases || (@words && $words[0] eq 'case'))) {
      $cases++ if @words && $words[0] eq 'case';
      pos($$s)++; @words = (); undef $word; next;
    }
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
        if ($piped_shell || (@c && $c[0] =~ $SHELL)) { print "(\n"; parse($body, $depth + 1); print ")\n"; }
      }
      @heredocs = (); $piped_shell = 0;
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
    if ($$s =~ /\G[<>]\(/gc) { subshell($s, $depth); $word = '' unless defined $word; next; }
    if ($$s =~ /\G(?:&>>?|[<>]+[&|]?)/gc) {
      undef $word if defined $word && $word =~ /^\d+$/;
      $end_word->(); $skip_next = 1; next;
    }
    if ($$s =~ /\G\(\((?:[^()]|\([^()]*\))*\)\)/gc) { $end_command->(); next; } # arithmetic
    if ($$s =~ /\G\(/gc) { $end_command->(); subshell($s, $depth); next; }
    if ($$s =~ /\G(\|\||&&|\|&?|[;&)])/gc) { my $op = $1; $end_command->(); $piped = $op =~ /^\|&?$/; next; }
    $word = '' unless defined $word;
    if    ($$s =~ /\G'([^']*)'/gc)        { $word .= $1; }
    elsif ($$s =~ /\G\$'([^'\\]*+(?:\\.[^'\\]*+)*+)'/gcs) { (my $t = $1) =~ s/\\(['"\\])/$1/g; $word .= $t; }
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
    next if $$s =~ /\G\\\r?\n/gc;
    if ($$s =~ /\G\\(["\\\$`])/gc) { $out .= $1; next; }
    $out .= dollar($s, $depth) // next_char($s);
  }
  return $out;
}

# $(...), `...` and ${...}. Returns the text as written, or undef.
sub dollar {
  my ($s, $depth) = @_;
  my $from = pos($$s);
  if    ($$s =~ /\G\$\(\((?:[^()]|\([^()]*\))*\)\)/gc) { }
  elsif ($$s =~ /\G\$\(/gc)      { subshell($s, $depth); }
  elsif ($$s =~ /\G`([^`]*)`/gc) { my $p = pos($$s); parse($1, $depth + 1); pos($$s) = $p; }
  elsif ($$s =~ /\G\$\{[^}]*\}/gc) { }
  else  { return undef; }
  return substr($$s, $from, pos($$s) - $from);
}

sub subshell { my ($s, $depth) = @_; print "(\n"; commands($s, ')', $depth); print ")\n"; }

sub next_char { my ($s) = @_; $$s =~ /\G(.)/gcs; return $1; }

# Wrapper options whose value is the next word.
my %VALUE;
BEGIN {
  %VALUE = (
    xargs => qr/^-[InPLsEdaJR]$/, nice => qr/^(?:-n|--adjustment)$/, env => qr/^(?:-[uC]|--unset|--chdir)$/,
    sudo => qr/^(?:-[ughpCUD]|--user|--group)$/, timeout => qr/^(?:-[ks]|--kill-after|--signal)$/,
    exec => qr/^-a$/, time => qr/^-[fo]$/, caffeinate => qr/^-[tw]$/,
  );
  $VALUE{gtimeout} = $VALUE{timeout};
}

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
      while (@w && $w[0] =~ /^-/) {
        my $option = shift @w;
        shift @w if @w && $VALUE{$wrapper} && $option =~ $VALUE{$wrapper};
      }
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
  if ($w[0] eq 'eval') { print "eval\n"; parse(join(' ', @w[1 .. $#w]), $depth + 1); return; }
  if ($w[0] =~ $SHELL) {
    for my $i (1 .. $#w - 1) {
      if ($w[$i] =~ /^-\w*c$/) { print "(\n"; parse($w[$i + 1], $depth + 1); print ")\n"; last; }
    }
  }
  s/[\n\x1f]/ /g for @w;
  print join($SEP, @w), "\n";
}
